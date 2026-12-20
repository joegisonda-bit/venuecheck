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
