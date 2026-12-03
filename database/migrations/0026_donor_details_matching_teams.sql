-- Donor details, recent supporters, matching gifts and peer-to-peer teams.
--
-- Donor email is kept so receipts can be sent. It is never returned by the public functions below:
-- anonymous donors appear as "Anonymous" and everyone else appears by the name they gave, or "A
-- supporter". Matched amounts are recorded for display only. The platform never moves money for a
-- match: a sponsor's match is a pledge the organizer honors, so raised_amount is not changed by it.

-- ===== Donor details on each donation =====

alter table public.donations
  add column donor_email text check (donor_email is null or (char_length(donor_email) between 3 and 254 and position('@' in donor_email) > 1)),
  add column donor_name text check (donor_name is null or char_length(donor_name) <= 120),
  add column anonymous boolean not null default false,
  add column donor_message text check (donor_message is null or char_length(donor_message) <= 500),
  add column matched_amount integer not null default 0 check (matched_amount >= 0);

-- ===== Peer-to-peer fundraising teams =====

create table public.fundraising_teams (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.campaigns(id),
  name text not null check (char_length(name) between 2 and 80),
  goal_amount integer check (goal_amount is null or goal_amount > 0),
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  unique (campaign_id, name)
);
alter table public.fundraising_teams enable row level security;
-- Team names and goals are public: they appear on the campaign page.
create policy fundraising_teams_public_read on public.fundraising_teams for select using (true);
grant select on public.fundraising_teams to benefitly_app;

alter table public.donations
  add column team_id uuid references public.fundraising_teams(id);

create function public.create_fundraising_team(target_campaign uuid, team_name text, team_goal integer)
returns public.fundraising_teams language plpgsql security definer set search_path = public as $$
declare campaign_owner uuid; campaign_org uuid; created public.fundraising_teams;
begin
  select owner_id, organization_id into campaign_owner, campaign_org from public.campaigns where id = target_campaign;
  if campaign_owner is null then raise exception 'campaign not found'; end if;
  if campaign_owner is distinct from public.current_user_id()
     and not (campaign_org is not null and public.has_permission(campaign_org, 'events.manage')) then
    raise exception 'not authorized to create teams for this campaign';
  end if;
  insert into public.fundraising_teams (campaign_id, name, goal_amount, created_by)
  values (target_campaign, team_name, team_goal, public.current_user_id())
  returning * into created;
  return created;
end;
$$;
revoke all on function public.create_fundraising_team(uuid, text, integer) from public;
grant execute on function public.create_fundraising_team(uuid, text, integer) to public;

-- ===== Matching gifts: a sponsor pledges to match donations up to a cap =====

create table public.campaign_match_offers (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.campaigns(id),
  sponsor_name text not null check (char_length(sponsor_name) between 2 and 120),
  cap_amount integer not null check (cap_amount > 0),
  matched_amount integer not null default 0 check (matched_amount >= 0 and matched_amount <= cap_amount),
  ends_at timestamptz,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);
alter table public.campaign_match_offers enable row level security;
-- Offers are read through campaign_match_status below; no direct client read policy is granted.

create function public.create_campaign_match_offer(target_campaign uuid, sponsor text, cap integer, offer_ends_at timestamptz)
returns public.campaign_match_offers language plpgsql security definer set search_path = public as $$
declare campaign_owner uuid; campaign_org uuid; created public.campaign_match_offers;
begin
  select owner_id, organization_id into campaign_owner, campaign_org from public.campaigns where id = target_campaign;
  if campaign_owner is null then raise exception 'campaign not found'; end if;
  if campaign_owner is distinct from public.current_user_id()
     and not (campaign_org is not null and public.has_permission(campaign_org, 'finance.manage')) then
    raise exception 'not authorized to add a match to this campaign';
  end if;
  insert into public.campaign_match_offers (campaign_id, sponsor_name, cap_amount, ends_at, created_by)
  values (target_campaign, sponsor, cap, offer_ends_at, public.current_user_id())
  returning * into created;
  return created;
end;
$$;
revoke all on function public.create_campaign_match_offer(uuid, text, integer, timestamptz) from public;
grant execute on function public.create_campaign_match_offer(uuid, text, integer, timestamptz) to public;

-- Called by the Stripe webhook after a donation settles. Idempotent: a donation is matched once.
-- Matches the donor's gift (not the tip) against the oldest open offer that still has room.
create function public.apply_campaign_match(target_donation uuid) returns integer
language plpgsql security definer set search_path = public as $$
declare d public.donations; offer public.campaign_match_offers; gift integer; matched integer;
begin
  select * into d from public.donations where id = target_donation;
  if d.id is null or d.status <> 'succeeded' or d.matched_amount > 0 then return 0; end if;
  gift := d.gross_amount - d.platform_contribution;

  select * into offer from public.campaign_match_offers
  where campaign_id = d.campaign_id
    and (ends_at is null or ends_at > now())
    and matched_amount < cap_amount
  order by created_at
  limit 1
  for update;
  if offer.id is null then return 0; end if;

  matched := least(gift, offer.cap_amount - offer.matched_amount);
  if matched <= 0 then return 0; end if;

  update public.campaign_match_offers set matched_amount = matched_amount + matched where id = offer.id;
  update public.donations set matched_amount = matched where id = d.id;
  return matched;
end;
$$;
revoke all on function public.apply_campaign_match(uuid) from public;
grant execute on function public.apply_campaign_match(uuid) to benefitly_app;

-- ===== Donation creation carries the donor's details and optional team =====
-- Replaces the 0003 version. The old signature is dropped first so the new defaulted parameters
-- do not create an ambiguous overload; existing eight-argument callers still resolve to this one.

drop function public.create_pending_donation(uuid, uuid, integer, integer, char(3), uuid, text, numeric);

create function public.create_pending_donation(
  target_campaign uuid, donor uuid, gross_amount integer, platform_contribution integer, currency_code char(3),
  donation_idempotency_key uuid, donation_provider_payment_id text, suggested_rate numeric,
  donor_email text default null, donor_name text default null, is_anonymous boolean default false,
  donor_message text default null, target_team uuid default null
) returns public.donations language plpgsql security definer set search_path = public as $$
declare inserted public.donations;
begin
  if not exists (select 1 from public.campaigns where id = target_campaign and status = 'published') then
    raise exception 'campaign % is not accepting donations', target_campaign;
  end if;
  if target_team is not null and not exists (
    select 1 from public.fundraising_teams where id = target_team and campaign_id = target_campaign
  ) then
    raise exception 'team does not belong to this campaign';
  end if;
  insert into public.donations (campaign_id, donor_id, gross_amount, platform_contribution, processor_fee, net_campaign_amount, currency, status,
    idempotency_key, provider_payment_id, donor_email, donor_name, anonymous, donor_message, team_id)
  values (target_campaign, donor, gross_amount, platform_contribution, 0, gross_amount - platform_contribution, currency_code, 'pending',
    donation_idempotency_key, donation_provider_payment_id, lower(trim(donor_email)), nullif(trim(donor_name), ''), is_anonymous,
    nullif(trim(donor_message), ''), target_team)
  on conflict (idempotency_key) do update set provider_payment_id = excluded.provider_payment_id
  returning * into inserted;
  if platform_contribution > 0 then
    insert into public.platform_contributions (donation_id, amount, currency, suggested_rate)
    values (inserted.id, platform_contribution, currency_code, suggested_rate)
    on conflict (donation_id) do nothing;
  end if;
  return inserted;
end;
$$;
revoke all on function public.create_pending_donation(uuid, uuid, integer, integer, char(3), uuid, text, numeric, text, text, boolean, text, uuid) from public;
grant execute on function public.create_pending_donation(uuid, uuid, integer, integer, char(3), uuid, text, numeric, text, text, boolean, text, uuid) to public;

-- ===== Public read functions: no emails, anonymous donors hidden =====

create function public.campaign_recent_supporters(target_campaign uuid, row_limit integer default 10)
returns table(display_name text, amount integer, given_at timestamptz, team_name text)
language sql stable security definer set search_path = public as $$
  select case when d.anonymous then 'Anonymous' else coalesce(d.donor_name, 'A supporter') end,
         d.gross_amount - d.platform_contribution,
         d.created_at,
         t.name
  from public.donations d
  join public.campaigns c on c.id = d.campaign_id and c.status = 'published'
  left join public.fundraising_teams t on t.id = d.team_id
  where d.campaign_id = target_campaign and d.status = 'succeeded'
  order by d.created_at desc
  limit least(greatest(row_limit, 0), 50)
$$;
revoke all on function public.campaign_recent_supporters(uuid, integer) from public;
grant execute on function public.campaign_recent_supporters(uuid, integer) to public;

create function public.campaign_team_totals(target_campaign uuid)
returns table(team_id uuid, team_name text, goal_amount integer, raised_amount bigint, supporter_count bigint)
language sql stable security definer set search_path = public as $$
  select t.id, t.name, t.goal_amount,
         coalesce(sum(d.gross_amount - d.platform_contribution) filter (where d.status = 'succeeded'), 0)::bigint,
         count(d.id) filter (where d.status = 'succeeded')::bigint
  from public.fundraising_teams t
  left join public.donations d on d.team_id = t.id
  where t.campaign_id = target_campaign
  group by t.id, t.name, t.goal_amount
  order by t.name
$$;
revoke all on function public.campaign_team_totals(uuid) from public;
grant execute on function public.campaign_team_totals(uuid) to public;

create function public.campaign_match_status(target_campaign uuid)
returns table(sponsor_name text, cap_amount integer, matched_amount integer, ends_at timestamptz)
language sql stable security definer set search_path = public as $$
  select o.sponsor_name, o.cap_amount, o.matched_amount, o.ends_at
  from public.campaign_match_offers o
  where o.campaign_id = target_campaign and (o.ends_at is null or o.ends_at > now())
  order by o.created_at
$$;
revoke all on function public.campaign_match_status(uuid) from public;
grant execute on function public.campaign_match_status(uuid) to public;
