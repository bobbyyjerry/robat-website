-- A privileged approval may authorize a real customer notification. Existing
-- approvals stay test-only. The Edge Function rechecks live payment/refunds.
alter table public.launch_review_requests add column is_test boolean not null default true;

create function public.launch_claim_approved_email(p_id uuid,p_token_hash text,p_payload jsonb,p_orders uuid[])
returns jsonb language plpgsql security invoker set search_path=public as $$
declare j public.launch_review_requests; n public.launch_notifications; claimed jsonb;
begin
  select * into j from public.launch_review_requests where id=p_id and token_hash=p_token_hash for update;
  if not found or j.expires_at<=now() then raise exception 'Email approval expired or invalid'; end if;
  if p_payload->'to' is distinct from jsonb_build_array(j.recipient_email) then raise exception 'Approved recipient mismatch'; end if;
  if j.notification_id is null then
    if not j.is_test and coalesce(cardinality(p_orders),0)=0 then raise exception 'Verified preorder required'; end if;
    claimed:=public.launch_claim_notification(j.campaign_id,j.campaign_version,j.recipient_email,p_payload,p_orders,j.is_test);
    if claimed is null then
      select * into n from public.launch_notifications where campaign_id=j.campaign_id and email=j.recipient_email and not is_test;
      if found then update public.launch_review_requests set notification_id=n.id where id=j.id; end if;
      return null;
    end if;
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
revoke all on function public.launch_claim_approved_email(uuid,text,jsonb,uuid[]) from public,anon,authenticated;
grant execute on function public.launch_claim_approved_email(uuid,text,jsonb,uuid[]) to service_role;
