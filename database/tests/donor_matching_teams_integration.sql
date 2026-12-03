-- Integration tests for migration 0026: donor details, recent supporters, matching gifts and
-- fundraising teams. Run as `benefitly_app` after every migration and bootstrap.sql. It creates
-- its own published campaign so it does not depend on integration.sql's data.
--
-- Usage (see database/README.md):
--   psql -U benefitly_app -d <db> -f database/tests/donor_matching_teams_integration.sql
\set ON_ERROR_STOP on
\pset pager off

-- ===== Setup: Alice creates a campaign, Bob (platform admin) approves it, Alice activates payouts =====
select set_config('app.user_id', '11111111-1111-1111-1111-111111111111', false);
select id as dmt_campaign_id from public.create_campaign_with_review(
  'Teams and matching test', 'A long enough story about a community fundraiser used to exercise teams and matching gifts.',
  'community', 'Springfield', 'USD', 500000, null, 'dmt-teams-matching-test-7f3a2c', 'Test beneficiary', 'Test'
) \gset
select set_config('app.user_id', '22222222-2222-2222-2222-222222222222', false);
select action from public.record_moderation_action(:'dmt_campaign_id', null, 'approve', 'Approved for test');
select set_config('app.user_id', '11111111-1111-1111-1111-111111111111', false);
select id from public.upsert_payment_account('11111111-1111-1111-1111-111111111111', null, 'stripe_connect', 'acct_dmt_test') \gset
select status from public.update_payment_account_status('stripe_connect', 'acct_dmt_test', 'active');

-- ===== Team creation: the campaign owner may create teams; an outsider may not =====
-- Psql variables are not interpolated inside DO blocks, so the IDs the assertions need are stored
-- as session settings first.
select set_config('dmt.campaign', :'dmt_campaign_id', false);

select id as team_red_id, name from public.create_fundraising_team(:'dmt_campaign_id', 'Red Runners', 100000) \gset
select name, goal_amount from public.fundraising_teams where id = :'team_red_id';

select set_config('app.user_id', '33333333-3333-3333-3333-333333333333', false);
do $$
declare failure text;
begin
  begin
    perform public.create_fundraising_team(current_setting('dmt.campaign')::uuid, 'Sneaky', 1000);
  exception when others then failure := sqlerrm; end;
  if failure is null then raise exception 'expected team creation by a donor to fail'; end if;
  raise notice 'expected failure (donor creating team): %', failure;
end $$;

-- ===== Donor details: email is stored lowercased, name and message are kept, anonymity is kept =====
select set_config('app.user_id', '', false);
select id as donation_named from public.create_pending_donation(
  :'dmt_campaign_id', null, 5000, 500, 'USD', gen_random_uuid(), 'pi_dmt_named', 0.1,
  'Dana.Donor@Example.com', 'Dana Donor', false, 'Keep going!', :'team_red_id'
) \gset
select id as donation_anon from public.create_pending_donation(
  :'dmt_campaign_id', null, 3000, 0, 'USD', gen_random_uuid(), 'pi_dmt_anon', 0.1,
  'anon@example.com', 'Should Stay Hidden', true, null, null
) \gset

select set_config('app.user_id', '11111111-1111-1111-1111-111111111111', false);
select donor_email, donor_name, anonymous, donor_message, team_id is not null as on_team
from public.donations where id = :'donation_named';
select donor_name, anonymous from public.donations where id = :'donation_anon';

-- Settle both gifts (as the webhook does), then check the public views.
select status from public.settle_donation('pi_dmt_named', 0);
select status from public.settle_donation('pi_dmt_anon', 0);

-- ===== Public supporters: no emails, anonymous donors hidden, team shown =====
select set_config('app.user_id', '', false);
select count(*) as supporter_rows from public.campaign_recent_supporters(:'dmt_campaign_id', 10);
select count(*) as anon_name_leaks from public.campaign_recent_supporters(:'dmt_campaign_id', 10)
where display_name = 'Should Stay Hidden';
select count(*) as anonymous_rows from public.campaign_recent_supporters(:'dmt_campaign_id', 10)
where display_name = 'Anonymous';
select display_name, team_name from public.campaign_recent_supporters(:'dmt_campaign_id', 10) where team_name is not null;

-- The public function must not expose an email column at all.
select count(*) as email_columns_exposed
from information_schema.columns
where table_schema = 'public' and table_name = 'campaign_recent_supporters' and column_name ilike '%email%';

-- ===== Team totals: only succeeded gifts count, and the team's gift is the donor's gift (not the tip) =====
select team_name, raised_amount, supporter_count from public.campaign_team_totals(:'dmt_campaign_id');

-- A team from another campaign cannot receive a donation.
select set_config('app.user_id', '11111111-1111-1111-1111-111111111111', false);
select id as other_campaign_id from public.create_campaign_with_review(
  'Second campaign for team check', 'Another long enough story used to check that a team cannot cross campaigns in the test.',
  'community', 'Springfield', 'USD', 500000, null, 'dmt-second-campaign-9b1e4d', 'Test beneficiary', 'Test'
) \gset
select set_config('app.user_id', '22222222-2222-2222-2222-222222222222', false);
select action from public.record_moderation_action(:'other_campaign_id', null, 'approve', 'Approved for test');
select set_config('app.user_id', '11111111-1111-1111-1111-111111111111', false);
select id as team_other_id from public.create_fundraising_team(:'other_campaign_id', 'Blue Walkers', null) \gset
select set_config('dmt.team_other', :'team_other_id', false);
select set_config('dmt.other', :'other_campaign_id', false);
select set_config('app.user_id', '', false);
-- A donation to the first campaign that names the second campaign's team must be refused.
do $$
declare failure text;
begin
  begin
    perform public.create_pending_donation(current_setting('dmt.campaign')::uuid, null, 1000, 0, 'USD', gen_random_uuid(),
      'pi_dmt_cross', 0.1, null, null, false, null, current_setting('dmt.team_other')::uuid);
  exception when others then failure := sqlerrm; end;
  if failure is null then raise exception 'expected a donation naming another campaign''s team to fail'; end if;
  raise notice 'expected failure (cross-campaign team): %', failure;
end $$;

-- ===== Matching gifts: a 5000-cent offer matches a 4500-cent gift in full, then only the remainder =====
select set_config('app.user_id', '11111111-1111-1111-1111-111111111111', false);
select id as offer_id from public.create_campaign_match_offer(:'dmt_campaign_id', 'Acme Foundation', 5000, null) \gset
select set_config('app.user_id', '', false);
select matched_amount from public.campaign_match_status(:'dmt_campaign_id') where sponsor_name = 'Acme Foundation';

-- Named gift: gross 5000, tip 500, so the gift is 4500 and the full 4500 is matched.
select public.apply_campaign_match(:'donation_named') as matched_named;
-- Applying the match again must not match the same gift twice.
select public.apply_campaign_match(:'donation_named') as matched_named_again;

-- Anonymous gift: gross 3000, tip 0, so only 500 of the 5000 cap remains and 500 is matched.
select public.apply_campaign_match(:'donation_anon') as matched_anon;

select matched_amount, cap_amount from public.campaign_match_status(:'dmt_campaign_id') where sponsor_name = 'Acme Foundation';

-- Once the cap is used up, further gifts are not matched.
select set_config('app.user_id', '11111111-1111-1111-1111-111111111111', false);
select id as donation_late from public.create_pending_donation(
  :'dmt_campaign_id', null, 2000, 0, 'USD', gen_random_uuid(), 'pi_dmt_late', 0.1, null, 'Late Donor', false, null, null
) \gset
select status from public.settle_donation('pi_dmt_late', 0);
select public.apply_campaign_match(:'donation_late') as matched_after_cap;

-- Only the campaign owner may add a match.
select set_config('app.user_id', '33333333-3333-3333-3333-333333333333', false);
do $$
declare failure text;
begin
  begin
    perform public.create_campaign_match_offer(current_setting('dmt.campaign', true)::uuid, 'Not Allowed Co', 1000, null);
  exception when others then failure := sqlerrm; end;
  if failure is null then raise exception 'expected match creation by a donor to fail'; end if;
  raise notice 'expected failure (donor adding match): %', failure;
end $$;

select 'donor_matching_teams_integration: all assertions ran' as result;
