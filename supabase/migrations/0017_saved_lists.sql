-- Saved lists: a member saves cards into named lists (for example, one per production) and compares candidates inside a list.
-- Lists are private to their owner. The saved person never knows, and nobody else can read the lists.

create table public.saved_lists (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null default auth.uid() references auth.users(id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 1 and 60),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index saved_lists_owner on public.saved_lists(owner, updated_at desc);

create table public.saved_items (
  list_id uuid not null references public.saved_lists(id) on delete cascade,
  card_id uuid not null references public.cards(id) on delete cascade,
  added_at timestamptz not null default now(),
  primary key (list_id, card_id)
);
create index saved_items_card on public.saved_items(card_id);

alter table public.saved_lists enable row level security;
alter table public.saved_items enable row level security;

create policy "own lists" on public.saved_lists for all
  using (owner = (select auth.uid())) with check (owner = (select auth.uid()));

-- an item belongs to one of my lists, and I can only add a card I am allowed to see (the cards policy applies inside the check)
create policy "own items read" on public.saved_items for select
  using (exists (select 1 from public.saved_lists l where l.id = list_id and l.owner = (select auth.uid())));
create policy "own items add" on public.saved_items for insert
  with check (exists (select 1 from public.saved_lists l where l.id = list_id and l.owner = (select auth.uid()))
    and exists (select 1 from public.cards c where c.id = card_id and c.owner <> (select auth.uid())));
create policy "own items remove" on public.saved_items for delete
  using (exists (select 1 from public.saved_lists l where l.id = list_id and l.owner = (select auth.uid())));

revoke all on public.saved_lists, public.saved_items from anon;
grant select, insert, update, delete on public.saved_lists to authenticated;
grant select, insert, delete on public.saved_items to authenticated;

-- limits: 50 lists per member, 200 cards per list; owner cannot be changed
create or replace function public.saved_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'saved_lists' then
    if tg_op = 'INSERT' and (select count(*) from public.saved_lists where owner = new.owner) >= 50 then
      raise exception 'SAVED_LISTS_LIMIT';
    end if;
    if tg_op = 'UPDATE' then new.owner := old.owner; new.created_at := old.created_at; end if;
    new.name := btrim(new.name); new.updated_at := now();
  else
    if (select count(*) from public.saved_items where list_id = new.list_id) >= 200 then
      raise exception 'SAVED_ITEMS_LIMIT';
    end if;
    update public.saved_lists set updated_at = now() where id = new.list_id;
  end if;
  return new;
end $$;
revoke all on function public.saved_guard() from public, anon, authenticated;
create trigger saved_lists_guard before insert or update on public.saved_lists for each row execute function public.saved_guard();
create trigger saved_items_guard before insert on public.saved_items for each row execute function public.saved_guard();
