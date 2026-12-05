-- Scoped review sends approved through privileged administration.
-- Each capability authorizes one fixed recipient, campaign version and payload.
-- No public or authenticated client can create/read these requests.
create table public.launch_review_requests (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.launch_campaigns(id),
  campaign_version timestamptz not null,
  recipient_email text not null check(recipient_email=lower(trim(recipient_email))),
  first_name text not null check(length(first_name) between 1 and 100),
  token_hash text not null unique check(token_hash ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null default now()+interval '15 minutes',
  notification_id uuid references public.launch_notifications(id),
  created_at timestamptz not null default now()
);
alter table public.launch_review_requests enable row level security;
revoke all on public.launch_review_requests from public,anon,authenticated;
grant all on public.launch_review_requests to service_role;

create function public.launch_claim_review(p_id uuid,p_token_hash text,p_payload jsonb)
returns jsonb language plpgsql security invoker set search_path=public as $$
declare j public.launch_review_requests; n public.launch_notifications; claimed jsonb;
begin
  select * into j from public.launch_review_requests where id=p_id and token_hash=p_token_hash for update;
  if not found or j.expires_at<=now() then raise exception 'Review authorization expired or invalid'; end if;
  if p_payload->'to' is distinct from jsonb_build_array(j.recipient_email) then raise exception 'Review recipient mismatch'; end if;
  if j.notification_id is null then
    claimed:=public.launch_claim_notification(j.campaign_id,j.campaign_version,j.recipient_email,p_payload,'{}',true);
    update public.launch_review_requests set notification_id=(claimed->>'id')::uuid where id=j.id;
    return claimed;
  end if;
  select * into n from public.launch_notifications where id=j.notification_id for update;
  if n.status in ('accepted','delivered','bounced') or not n.retryable or n.lease_until>now() then return null; end if;
  if n.first_attempt_at<now()-interval '23 hours' then return null; end if;
  update public.launch_notifications set status='pending',attempts=attempts+1,last_attempt_at=now(),lease_until=now()+interval '2 minutes',error=null
    where id=n.id returning * into n;
  return to_jsonb(n);
end $$;
revoke all on function public.launch_claim_review(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.launch_claim_review(uuid,text,jsonb) to service_role;
