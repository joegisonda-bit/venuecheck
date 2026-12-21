-- Hearth database: broker-free NYC apartments with a public honor system.
-- Every table has row-level security. Moderation runs only through
-- security-definer functions that check the caller is a moderator.

create extension if not exists pgcrypto;

-- People ---------------------------------------------------------------
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'Neighbor' check (char_length(display_name) <= 60),
  is_moderator boolean not null default false,
  banned boolean not null default false,
  created_at timestamptz not null default now()
);
alter table public.profiles enable row level security;
create policy "profiles are public" on public.profiles for select using (true);
create policy "edit own name" on public.profiles for update using (id = auth.uid()) with check (id = auth.uid());
revoke update on public.profiles from anon, authenticated;
grant update (display_name) on public.profiles to authenticated;

create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, display_name)
  values (new.id, coalesce(nullif(split_part(new.email, '@', 1), ''), 'Neighbor'));
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

create function public.is_mod() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select is_moderator from public.profiles where id = auth.uid()), false)
$$;
create function public.is_banned() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select banned from public.profiles where id = auth.uid()), false)
$$;

-- Listings -------------------------------------------------------------
create table public.listings (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  building text not null check (char_length(building) between 2 and 80),
  title text not null check (char_length(title) <= 120),
  poster_role text not null check (poster_role in ('Owner','On-site property manager','Leasing office staff')),
  hood text not null,
  address text not null check (char_length(address) <= 120),
  beds smallint not null check (beds between 0 and 3),
  baths numeric(3,1) not null default 1 check (baths between 1 and 5),
  sqft integer check (sqft is null or sqft between 150 and 5000),
  rent integer not null check (rent between 300 and 50000),
  deposit integer not null default 0 check (deposit between 0 and 100000),
  broker_fee integer not null default 0 check (broker_fee = 0),
  available_on date,
  description text check (char_length(description) <= 1000),
  phone text check (char_length(phone) <= 30),
  email text check (char_length(email) <= 120),
  status text not null default 'pending' check (status in ('pending','verified','review','removed','rented')),
  report_count integer not null default 0,
  confirm_count integer not null default 0,
  cleared_at timestamptz,
  rented_at timestamptz,
  created_at timestamptz not null default now()
);
create index on public.listings (status, hood);
alter table public.listings enable row level security;
create policy "public listings" on public.listings for select
  using (status in ('pending','verified','rented') or owner_id = auth.uid() or public.is_mod());
create policy "owners post their own" on public.listings for insert
  with check (owner_id = auth.uid() and not public.is_banned() and status = 'pending'
              and report_count = 0 and confirm_count = 0 and broker_fee = 0);
-- No direct updates or deletes: status changes go through functions below.

-- Ownership proof is private to the poster and moderators.
create table public.listing_proofs (
  listing_id uuid primary key references public.listings(id) on delete cascade,
  proof_type text not null check (proof_type in ('NYC Borough-Block-Lot (BBL) number','HPD building registration number','ACRIS deed document ID')),
  proof_no text not null check (char_length(proof_no) between 3 and 40)
);
alter table public.listing_proofs enable row level security;
create policy "poster and moderators read proof" on public.listing_proofs for select
  using (public.is_mod() or exists (select 1 from public.listings l where l.id = listing_id and l.owner_id = auth.uid()));
create policy "poster adds proof" on public.listing_proofs for insert
  with check (exists (select 1 from public.listings l where l.id = listing_id and l.owner_id = auth.uid()));

-- Reports and confirmations -----------------------------------------------
create table public.reports (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  reporter_id uuid not null references public.profiles(id) on delete cascade,
  reason text not null check (char_length(reason) <= 80),
  note text check (char_length(note) <= 500),
  created_at timestamptz not null default now(),
  unique (listing_id, reporter_id)
);
alter table public.reports enable row level security;
create policy "report as yourself" on public.reports for insert
  with check (reporter_id = auth.uid() and not public.is_banned()
              and not exists (select 1 from public.listings l where l.id = listing_id and l.owner_id = auth.uid()));
create policy "see own reports; moderators see all" on public.reports for select
  using (reporter_id = auth.uid() or public.is_mod());

create table public.confirmations (
  listing_id uuid not null references public.listings(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (listing_id, user_id)
);
alter table public.confirmations enable row level security;
create policy "confirmations are public" on public.confirmations for select using (true);
create policy "confirm as yourself" on public.confirmations for insert
  with check (user_id = auth.uid() and not public.is_banned()
              and not exists (select 1 from public.listings l where l.id = listing_id and l.owner_id = auth.uid()));

-- Three reports from different people (since the last clearance) hide a listing.
create function public.after_report() returns trigger
language plpgsql security definer set search_path = public as $$
declare n integer;
begin
  select count(*) into n from public.reports r join public.listings l on l.id = r.listing_id
   where r.listing_id = new.listing_id and r.created_at > coalesce(l.cleared_at, '-infinity');
  update public.listings set report_count = n,
    status = case when n >= 3 and status in ('pending','verified') then 'review' else status end
   where id = new.listing_id;
  return new;
end $$;
create trigger reports_count after insert on public.reports for each row execute function public.after_report();

create function public.after_confirm() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update public.listings set confirm_count = (select count(*) from public.confirmations where listing_id = new.listing_id)
   where id = new.listing_id;
  return new;
end $$;
create trigger confirms_count after insert on public.confirmations for each row execute function public.after_confirm();

-- Public trust ledger ------------------------------------------------------
create table public.ledger (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid references public.listings(id) on delete set null,
  title text not null,
  action text not null check (action in ('Removed','Cleared','Verified')),
  why text not null,
  created_at timestamptz not null default now()
);
alter table public.ledger enable row level security;
create policy "ledger is public" on public.ledger for select using (true);

create function public.moderate(p_listing uuid, p_action text, p_why text) returns void
language plpgsql security definer set search_path = public as $$
declare l public.listings;
begin
  if not public.is_mod() then raise exception 'Only moderators can do this'; end if;
  select * into l from public.listings where id = p_listing for update;
  if not found then raise exception 'Listing not found'; end if;
  if p_action = 'Removed' then
    update public.listings set status = 'removed' where owner_id = l.owner_id and status <> 'rented';
    update public.profiles set banned = true where id = l.owner_id;
  elsif p_action = 'Cleared' then
    update public.listings set status = case when exists (select 1 from public.ledger where listing_id = p_listing and action = 'Verified') then 'verified' else 'pending' end,
      cleared_at = now(), report_count = 0 where id = p_listing;
  elsif p_action = 'Verified' then
    update public.listings set status = case when status = 'pending' then 'verified' else status end where id = p_listing;
  else raise exception 'Unknown action';
  end if;
  insert into public.ledger (listing_id, title, action, why) values (p_listing, l.title || ' · ' || l.building, p_action, left(p_why, 200));
end $$;
revoke execute on function public.moderate(uuid, text, text) from public, anon;
grant execute on function public.moderate(uuid, text, text) to authenticated;

create function public.mark_rented(p_listing uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.listings set status = 'rented', rented_at = now()
   where id = p_listing and owner_id = auth.uid() and status in ('pending','verified');
  if not found then raise exception 'Not your listing, or it can no longer be changed'; end if;
end $$;
revoke execute on function public.mark_rented(uuid) from public, anon;
grant execute on function public.mark_rented(uuid) to authenticated;

-- Neighbors board ----------------------------------------------------------
create table public.posts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  hood text not null,
  kind text not null check (kind in ('Question','Tip','Roommate')),
  body text not null check (char_length(body) between 1 and 600),
  created_at timestamptz not null default now()
);
alter table public.posts enable row level security;
create policy "posts are public" on public.posts for select using (true);
create policy "post as yourself" on public.posts for insert with check (user_id = auth.uid() and not public.is_banned());
create policy "delete own posts" on public.posts for delete using (user_id = auth.uid() or public.is_mod());

-- Honor points for the signed-in person.
create function public.my_honor() returns table (points integer, reports integer, upheld integer, not_upheld integer, confirmed integer)
language sql stable security definer set search_path = public as $$
  with r as (
    select r.listing_id, r.created_at,
      (select action from public.ledger g where g.listing_id = r.listing_id and g.created_at > r.created_at and g.action in ('Removed','Cleared') order by g.created_at limit 1) as outcome
    from public.reports r where r.reporter_id = auth.uid()),
  c as (select count(*)::int n from public.confirmations where user_id = auth.uid())
  select (10 * count(*) filter (where outcome = 'Removed') - 5 * count(*) filter (where outcome = 'Cleared') + 2 * (select n from c))::int,
         count(*)::int, count(*) filter (where outcome = 'Removed')::int, count(*) filter (where outcome = 'Cleared')::int, (select n from c)
  from r
$$;

-- Internal functions are not callable through the API. Triggers still run them.
revoke execute on function public.after_confirm(), public.after_report(), public.handle_new_user(), public.my_honor() from public, anon, authenticated;
revoke execute on function public.is_mod(), public.is_banned() from public;
grant execute on function public.is_mod(), public.is_banned() to anon, authenticated;

-- Listing photos -------------------------------------------------------------
-- Public bucket: photos are meant to be seen. Only a listing's poster can add
-- photos to it (up to 12), inside a folder named after the listing's id.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('listing-photos', 'listing-photos', true, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

create table public.listing_photos (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  path text not null unique check (path ~ '^[0-9a-f-]{36}/[A-Za-z0-9._-]{1,80}$'),
  position smallint not null default 0 check (position between 0 and 99),
  created_at timestamptz not null default now(),
  check (split_part(path, '/', 1) = listing_id::text)
);
create index on public.listing_photos (listing_id, position);
alter table public.listing_photos enable row level security;

create function public.photo_count(p_listing uuid) returns integer
language sql stable security definer set search_path = public as $$
  select count(*)::int from public.listing_photos where listing_id = p_listing
$$;
revoke execute on function public.photo_count(uuid) from public;
grant execute on function public.photo_count(uuid) to authenticated;

create policy "photos of visible listings" on public.listing_photos for select
  using (exists (select 1 from public.listings l where l.id = listing_id));
create policy "poster adds photos" on public.listing_photos for insert to authenticated
  with check (not public.is_banned()
    and exists (select 1 from public.listings l where l.id = listing_id and l.owner_id = auth.uid() and l.status in ('pending','verified'))
    and public.photo_count(listing_id) < 12);
create policy "poster or moderator removes photos" on public.listing_photos for delete to authenticated
  using (public.is_mod() or exists (select 1 from public.listings l where l.id = listing_id and l.owner_id = auth.uid()));

create policy "poster uploads listing photos" on storage.objects for insert to authenticated
  with check (bucket_id = 'listing-photos' and not public.is_banned()
    and exists (select 1 from public.listings l where l.id::text = (storage.foldername(name))[1] and l.owner_id = auth.uid() and l.status in ('pending','verified')));
create policy "poster or moderator deletes listing photos" on storage.objects for delete to authenticated
  using (bucket_id = 'listing-photos' and (owner_id = auth.uid()::text or public.is_mod()));

-- Privacy: who vouched for a listing is private (the count stays public),
-- and people can delete their own account and everything tied to it.
drop policy "confirmations are public" on public.confirmations;
create policy "see own confirmations; moderators see all" on public.confirmations for select
  using (user_id = auth.uid() or public.is_mod());

create function public.delete_my_account() returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  delete from auth.users where id = auth.uid();
end $$;
revoke execute on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

-- ===== Renter alerts (waitlist), private messages and tour requests =====
-- ---------- renter waitlist: saved searches ----------
create table public.alerts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  hood text check (hood is null or char_length(hood) <= 20),
  max_rent integer check (max_rent is null or max_rent between 300 and 50000),
  min_beds smallint check (min_beds is null or min_beds between 0 and 3),
  seen_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create index on public.alerts(user_id);
alter table public.alerts enable row level security;
create function public.my_alert_count() returns integer language sql stable security definer set search_path = public as $$
  select count(*)::int from public.alerts where user_id = auth.uid() $$;
create policy "see own alerts" on public.alerts for select to authenticated using (user_id = auth.uid());
create policy "add own alerts" on public.alerts for insert to authenticated
  with check (user_id = auth.uid() and public.my_alert_count() < 10);
create policy "update own alerts" on public.alerts for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "delete own alerts" on public.alerts for delete to authenticated using (user_id = auth.uid());

-- Public, anonymous totals: how many renters are waiting in each neighborhood ('any' = anywhere).
create function public.waitlist_counts() returns table(hood text, renters bigint)
language sql stable security definer set search_path = public as $$
  select coalesce(hood, 'any'), count(distinct user_id) from public.alerts group by 1 $$;
grant execute on function public.waitlist_counts() to anon, authenticated;

-- ---------- private conversations between a renter and a listing's poster ----------
create table public.threads (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.listings(id) on delete cascade,
  renter_id uuid not null references public.profiles(id) on delete cascade,
  owner_id uuid not null references public.profiles(id) on delete cascade,
  last_at timestamptz not null default now(),
  renter_read timestamptz not null default now(),
  owner_read timestamptz not null default 'epoch',
  created_at timestamptz not null default now(),
  unique (listing_id, renter_id)
);
create index on public.threads(renter_id);
create index on public.threads(owner_id);
alter table public.threads enable row level security;
create policy "participants see the conversation" on public.threads for select to authenticated
  using (renter_id = auth.uid() or owner_id = auth.uid());

create function public.in_thread(t uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.threads where id = t and auth.uid() in (renter_id, owner_id)) $$;

-- Start (or reopen) a conversation about a live listing. Returns the conversation id.
create function public.start_thread(p_listing uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare l public.listings; tid uuid;
begin
  if auth.uid() is null then raise exception 'Please sign in first.'; end if;
  if public.is_banned() then raise exception 'Your account can no longer send messages.'; end if;
  select * into l from public.listings where id = p_listing;
  if l.id is null or l.status not in ('pending','verified') then raise exception 'This home is no longer available.'; end if;
  if l.owner_id = auth.uid() then raise exception 'This is your own listing.'; end if;
  insert into public.threads (listing_id, renter_id, owner_id) values (l.id, auth.uid(), l.owner_id)
    on conflict (listing_id, renter_id) do update set listing_id = excluded.listing_id
    returning id into tid;
  return tid;
end $$;
revoke execute on function public.start_thread(uuid) from public, anon;
grant execute on function public.start_thread(uuid) to authenticated;

create function public.mark_thread_read(p_thread uuid) returns void
language sql security definer set search_path = public as $$
  update public.threads set
    renter_read = case when renter_id = auth.uid() then now() else renter_read end,
    owner_read  = case when owner_id  = auth.uid() then now() else owner_read  end
  where id = p_thread and auth.uid() in (renter_id, owner_id) $$;
revoke execute on function public.mark_thread_read(uuid) from public, anon;
grant execute on function public.mark_thread_read(uuid) to authenticated;

create table public.messages (
  id uuid primary key default gen_random_uuid(),
  thread_id uuid not null references public.threads(id) on delete cascade,
  sender_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  body text not null check (char_length(trim(body)) between 1 and 2000),
  created_at timestamptz not null default now()
);
create index on public.messages(thread_id, created_at);
alter table public.messages enable row level security;
create policy "participants read messages" on public.messages for select to authenticated using (public.in_thread(thread_id));
create policy "participants send messages" on public.messages for insert to authenticated
  with check (sender_id = auth.uid() and public.in_thread(thread_id) and not public.is_banned());

-- ---------- tour requests ----------
create table public.tours (
  id uuid primary key default gen_random_uuid(),
  thread_id uuid not null references public.threads(id) on delete cascade,
  proposed_by uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  at timestamptz not null,
  status text not null default 'pending' check (status in ('pending','confirmed','declined','cancelled')),
  created_at timestamptz not null default now()
);
create index on public.tours(thread_id);
alter table public.tours enable row level security;
create policy "participants see tours" on public.tours for select to authenticated using (public.in_thread(thread_id));
create policy "participants propose tours" on public.tours for insert to authenticated
  with check (proposed_by = auth.uid() and public.in_thread(thread_id) and not public.is_banned()
              and status = 'pending' and at > now() and at < now() + interval '120 days');

-- Confirm or decline: only the other person. Cancel: either person.
create function public.respond_tour(p_tour uuid, p_action text) returns void
language plpgsql security definer set search_path = public as $$
declare tr public.tours;
begin
  select * into tr from public.tours where id = p_tour;
  if tr.id is null or not public.in_thread(tr.thread_id) then raise exception 'Tour not found.'; end if;
  if p_action in ('confirmed','declined') then
    if tr.proposed_by = auth.uid() then raise exception 'The other person has to answer this request.'; end if;
    if tr.status <> 'pending' then raise exception 'This request was already answered.'; end if;
  elsif p_action = 'cancelled' then
    if tr.status not in ('pending','confirmed') then raise exception 'This tour is not active.'; end if;
  else raise exception 'Unknown action.'; end if;
  update public.tours set status = p_action where id = p_tour;
  update public.threads set last_at = now() where id = tr.thread_id;
end $$;
revoke execute on function public.respond_tour(uuid, text) from public, anon;
grant execute on function public.respond_tour(uuid, text) to authenticated;

-- New message or tour request: move the conversation to the top and mark it read for the sender.
create function public.after_thread_activity() returns trigger
language plpgsql security definer set search_path = public as $$
declare who uuid := coalesce(auth.uid(), (to_jsonb(new)->>'sender_id')::uuid, (to_jsonb(new)->>'proposed_by')::uuid);
begin
  update public.threads set last_at = now(),
    renter_read = case when renter_id = who then now() else renter_read end,
    owner_read  = case when owner_id  = who then now() else owner_read  end
  where id = new.thread_id;
  return new;
end $$;
create trigger messages_activity after insert on public.messages for each row execute function public.after_thread_activity();
create trigger tours_activity after insert on public.tours for each row execute function public.after_thread_activity();
revoke execute on function public.after_thread_activity() from public, anon, authenticated;
revoke execute on function public.my_alert_count() from public, anon;
revoke execute on function public.in_thread(uuid) from public, anon;

-- ---------- Neighbors board: replies, helpful votes, "lives here", best answer ----------
alter table public.posts
  add column parent_id uuid references public.posts(id) on delete cascade,
  add column lives_here boolean not null default false,
  add column answer_id uuid references public.posts(id) on delete set null;
alter table public.posts drop constraint if exists posts_kind_check;
alter table public.posts add constraint posts_kind_check check (kind in ('Question','Tip','Heads-up','Roommate','Reply'));
alter table public.posts drop constraint if exists posts_body_check;
alter table public.posts add constraint posts_body_check check (char_length(trim(body)) between 1 and 1000);
create index if not exists posts_parent_idx on public.posts(parent_id);

-- Replies always belong to a top-level post, share its neighborhood and are marked 'Reply'.
create function public.before_post() returns trigger
language plpgsql security definer set search_path = public as $$
declare par public.posts;
begin
  new.answer_id := null;
  if new.parent_id is not null then
    select * into par from public.posts where id = new.parent_id;
    if par.id is null then raise exception 'That post was removed.'; end if;
    if par.parent_id is not null then
      select * into par from public.posts where id = par.parent_id;
      new.parent_id := par.id;
    end if;
    new.hood := par.hood; new.kind := 'Reply';
  elsif new.kind = 'Reply' then raise exception 'Choose what kind of post this is.';
  end if;
  return new;
end $$;
create trigger posts_before_insert before insert on public.posts for each row execute function public.before_post();
revoke execute on function public.before_post() from public, anon, authenticated;

create table public.post_likes (
  post_id uuid not null references public.posts(id) on delete cascade,
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (post_id, user_id)
);
alter table public.post_likes enable row level security;
create policy "helpful votes are public" on public.post_likes for select using (true);
create policy "vote as yourself" on public.post_likes for insert to authenticated with check (user_id = auth.uid() and not public.is_banned());
create policy "remove own vote" on public.post_likes for delete to authenticated using (user_id = auth.uid());

-- The person who asked picks (or clears) the best answer among the replies.
create function public.mark_best_answer(p_post uuid, p_reply uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_reply is not null and not exists (select 1 from public.posts where id = p_reply and parent_id = p_post) then
    raise exception 'That reply is not part of this conversation.';
  end if;
  update public.posts set answer_id = p_reply where id = p_post and parent_id is null and user_id = auth.uid();
  if not found then raise exception 'Only the person who posted can choose the best answer.'; end if;
end $$;
revoke execute on function public.mark_best_answer(uuid, uuid) from public, anon;
grant execute on function public.mark_best_answer(uuid, uuid) to authenticated;

-- ---------- New accounts take the name chosen at sign-up ----------
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, display_name)
  values (new.id, coalesce(nullif(left(btrim(new.raw_user_meta_data->>'display_name'), 60), ''),
                           nullif(split_part(new.email, '@', 1), ''), 'Neighbor'));
  return new;
end $$;

-- Anonymous visitor counter (migration: visitor_counter)
create table public.page_views (
  day date not null default (now() at time zone 'America/New_York')::date,
  page text not null check (page ~ '^[a-z]{1,20}$'),
  vid text not null check (vid ~ '^[a-z0-9]{8,40}$'),
  at timestamptz not null default now(),
  primary key (day, page, vid)
);
alter table public.page_views enable row level security;
create function public.log_view(p_page text, p_vid text) returns void
language sql security definer set search_path = public as $$
  insert into public.page_views(page, vid) values (p_page, p_vid) on conflict do nothing;
$$;
create function public.view_stats() returns json
language plpgsql security definer set search_path = public as $$
declare d date := (now() at time zone 'America/New_York')::date; r json;
begin
  if not public.is_mod() then raise exception 'Only moderators can do this'; end if;
  select json_build_object(
    'today', (select json_build_object('visitors', count(distinct vid), 'views', count(*)) from page_views where day = d),
    'week',  (select json_build_object('visitors', count(distinct vid), 'views', count(*)) from page_views where day > d - 7),
    'month', (select json_build_object('visitors', count(distinct vid), 'views', count(*)) from page_views where day > d - 30),
    'all',   (select json_build_object('visitors', count(distinct vid), 'views', count(*)) from page_views),
    'days',  (select coalesce(json_agg(x order by x.day), '[]') from (
               select g::date as day, (select count(distinct vid) from page_views p where p.day = g::date) as visitors
               from generate_series(d - 13, d, interval '1 day') g) x),
    'pages', (select coalesce(json_agg(x), '[]') from (
               select page, count(*) as views from page_views where day > d - 30
               group by page order by count(*) desc limit 8) x)
  ) into r;
  return r;
end $$;
revoke execute on function public.view_stats() from public, anon;
grant execute on function public.view_stats() to authenticated;
revoke execute on function public.log_view(text, text) from public;
grant execute on function public.log_view(text, text) to anon, authenticated;

-- Visitor counter v2 (migration: visitor_counter_dedupe): page_views gains net/dev, which are
-- daily-salted hashes of network and network+browser (IPs are never stored). Moderators'
-- browsers go in hidden_vids; view_stats() leaves them and their networks out and counts a
-- device seen in several browsers on one day as one person. Full bodies live in the migration.
-- create table public.app_salt (...); create table public.hidden_vids (...);
-- function public.hide_my_visits(p_vid text)  -- moderators only

-- Email alerts (migration: notify_on_new_posts): after insert on posts and listings,
-- pg_net calls the notify-post edge function (supabase/functions/notify-post), which emails
-- hearthnycmove@gmail.com through Resend once RESEND_API_KEY is set as a function secret.
-- create table public.notify_log (kind text, id uuid, primary key (kind, id));
-- create trigger notify_new_post after insert on public.posts ... execute function public.notify_new_row();
-- create trigger notify_new_listing after insert on public.listings ... execute function public.notify_new_row();
