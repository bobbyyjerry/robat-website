-- Additive launch update system. Does not update orders or payment records.
create table if not exists public.launch_campaigns (
  id uuid primary key default gen_random_uuid(),
  name text not null check(length(name) between 1 and 120),
  subject text not null check(length(subject) between 1 and 200),
  body text not null check(length(body) between 1 and 12000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  locked_at timestamptz
);
create table if not exists public.launch_notifications (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.launch_campaigns(id),
  email text not null check(email = lower(trim(email))),
  is_test boolean not null default false,
  order_ids uuid[] not null default '{}',
  payload jsonb not null,
  status text not null default 'pending' check(status in ('pending','accepted','delivered','failed','unknown','bounced')),
  provider_id text,
  error text,
  retryable boolean not null default true,
  attempts integer not null default 0,
  first_attempt_at timestamptz not null default now(),
  last_attempt_at timestamptz not null default now(),
  lease_until timestamptz,
  created_at timestamptz not null default now()
);
create unique index if not exists launch_one_customer_per_update on public.launch_notifications(campaign_id,email) where not is_test;
create index if not exists launch_notifications_campaign on public.launch_notifications(campaign_id,created_at);
create table if not exists public.launch_audiences (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.launch_campaigns(id),
  campaign_version timestamptz not null,
  emails text[] not null,
  created_by uuid not null,
  expires_at timestamptz not null default (now() + interval '10 minutes')
);
alter table public.launch_campaigns enable row level security;
alter table public.launch_notifications enable row level security;
alter table public.launch_audiences enable row level security;
revoke all on public.launch_campaigns,public.launch_notifications,public.launch_audiences from anon,authenticated;
grant all on public.launch_campaigns,public.launch_notifications,public.launch_audiences to service_role;
-- All access goes through an Edge Function which validates the admin's Auth token.

create or replace function public.launch_save_campaign(p_id uuid,p_name text,p_subject text,p_body text)
returns public.launch_campaigns language plpgsql security invoker set search_path=public as $$
declare c public.launch_campaigns;
begin
  if p_id is null then
    insert into public.launch_campaigns(name,subject,body) values(p_name,p_subject,p_body) returning * into c;
  else
    select * into c from public.launch_campaigns where id=p_id for update;
    if not found or c.locked_at is not null then raise exception 'Create a new update. This campaign is already locked.'; end if;
    update public.launch_campaigns set name=p_name,subject=p_subject,body=p_body,updated_at=clock_timestamp() where id=p_id returning * into c;
  end if;
  return c;
end $$;

create or replace function public.launch_claim_notification(p_campaign uuid,p_version timestamptz,p_email text,p_payload jsonb,p_orders uuid[],p_test boolean default false)
returns jsonb language plpgsql security invoker set search_path=public as $$
declare c public.launch_campaigns; n public.launch_notifications;
begin
  select * into c from public.launch_campaigns where id=p_campaign for update;
  if not found or c.updated_at<>p_version then raise exception 'Campaign changed. Preview and check recipients again.'; end if;
  if p_test then
    insert into public.launch_notifications(campaign_id,email,is_test,payload,order_ids)
    values(p_campaign,lower(trim(p_email)),true,p_payload,'{}') returning * into n;
  else
    insert into public.launch_notifications(campaign_id,email,payload,order_ids)
    values(p_campaign,lower(trim(p_email)),p_payload,p_orders) on conflict(campaign_id,email) where not is_test do nothing;
    select * into n from public.launch_notifications where campaign_id=p_campaign and email=lower(trim(p_email)) and not is_test for update;
    if n.status in ('accepted','delivered','bounced') or not n.retryable or n.lease_until>now() then return null; end if;
    -- Unknown provider outcomes must never be resent after its 24-hour idempotency window.
    if n.attempts>0 and n.status in ('pending','unknown') and n.first_attempt_at<now()-interval '23 hours' then
      update public.launch_notifications set status='unknown',retryable=false,error='Provider outcome requires manual verification. Automatic retry blocked.' where id=n.id;
      return null;
    end if;
    if n.status='failed' and n.first_attempt_at<now()-interval '23 hours' then
      update public.launch_notifications set first_attempt_at=now() where id=n.id;
    end if;
    update public.launch_campaigns set locked_at=coalesce(locked_at,now()) where id=p_campaign;
  end if;
  update public.launch_notifications set status='pending',attempts=attempts+1,last_attempt_at=now(),lease_until=now()+interval '2 minutes',error=null
    where id=n.id returning * into n;
  return to_jsonb(n);
end $$;
revoke all on function public.launch_save_campaign(uuid,text,text,text) from public,anon,authenticated;
revoke all on function public.launch_claim_notification(uuid,timestamptz,text,jsonb,uuid[],boolean) from public,anon,authenticated;
grant execute on function public.launch_save_campaign(uuid,text,text,text) to service_role;
grant execute on function public.launch_claim_notification(uuid,timestamptz,text,jsonb,uuid[],boolean) to service_role;

insert into public.settings(key,value,is_public) values ('launch_update','{"enabled":true,"officialDate":null,"heading":"A LITTLE MORE TIME. A BETTER ROBAT EXPERIENCE.","body":"To everyone who has been waiting for ROBAT GENERA, we have an important update.\n\nOur original launch was scheduled for December 7, 2026. However, we need a little more time to complete our final preparations.\n\nAt ROBAT, we''re building more than just clothing. We''re creating something that represents quality, confidence, and purpose. We want every detail to reflect that vision.\n\nRather than rush the process, we''ve decided to give ourselves a little more time to prepare for the release.\n\nThe good news is that we''re still targeting December 2026 for our official launch.\n\nTo everyone who has supported us and placed a preorder, thank you for believing in ROBAT.\n\nThe wait is almost over.","signoff":"ROBAT — BUILT FOR MORE."}'::jsonb,true) on conflict(key) do nothing;
insert into public.launch_campaigns(name,subject,body) select 'December 2026 launch update','An Important Update on Your ROBAT GENERA Preorder','A PERSONAL MESSAGE FROM ROBAT

Hi {{first_name}},

First, thank you for being one of the first people to believe in ROBAT.

When you placed your preorder for ROBAT GENERA, you became part of something we''re building with passion, purpose, and a commitment to quality.

Our original launch was scheduled for December 7, 2026. However, we need a little more time to complete our final preparations.

Rather than rush the release, we''ve decided to adjust our launch schedule so we can deliver the experience we want for everyone who has supported us.

**Our new target is still December 2026**, and we''ll announce the confirmed launch date as soon as it''s finalized.

Your preorder remains confirmed, and your payment has been successfully received. No additional action or payment is required.

We understand that you''ve trusted us with your money, and we genuinely appreciate your patience and support.

We''ll continue keeping you updated as we move closer to the official release.

Thank you for being part of the beginning.

**The wait will be worth it.**

With appreciation,

**Founder, ROBAT**

**ROBAT — BUILT FOR MORE.**' where not exists(select 1 from public.launch_campaigns where name='December 2026 launch update');
