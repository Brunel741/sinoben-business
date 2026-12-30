-- SinoBen V3 — schéma privé multi-utilisateur Supabase
-- À exécuter dans Supabase > SQL Editor APRÈS avoir créé le compte propriétaire dans Authentication > Users.
create extension if not exists pgcrypto;

create table if not exists public.workspaces (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  created_at timestamptz not null default now()
);
create table if not exists public.workspace_members (
  workspace_id uuid not null references public.workspaces(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null default 'member' check (role in ('owner','admin','member')),
  created_at timestamptz not null default now(),
  primary key (workspace_id,user_id), unique(user_id,workspace_id)
);
create table if not exists public.workspace_data (
  workspace_id uuid primary key references public.workspaces(id) on delete cascade,
  payload jsonb not null default '{"settings":{"rate":100,"air":9000,"sea":255000,"company":"SinoBen"},"clients":[],"orders":[],"shipments":[],"expenses":[],"products":[],"payments":[]}'::jsonb,
  version bigint not null default 1,
  updated_at timestamptz not null default now()
);

create or replace function public.is_sinoben_member(target_workspace uuid)
returns boolean language sql stable security definer set search_path=public
as $$ select exists(select 1 from public.workspace_members where workspace_id=target_workspace and user_id=auth.uid()); $$;
revoke all on function public.is_sinoben_member(uuid) from public;
grant execute on function public.is_sinoben_member(uuid) to authenticated;

alter table public.workspaces enable row level security;
alter table public.workspace_members enable row level security;
alter table public.workspace_data enable row level security;
drop policy if exists "members can read own workspace" on public.workspaces;
create policy "members can read own workspace" on public.workspaces for select to authenticated using (public.is_sinoben_member(id));
drop policy if exists "members can read membership" on public.workspace_members;
create policy "members can read membership" on public.workspace_members for select to authenticated using (user_id=auth.uid());
drop policy if exists "members can read workspace data" on public.workspace_data;
create policy "members can read workspace data" on public.workspace_data for select to authenticated using (public.is_sinoben_member(workspace_id));
-- Aucune insertion/mise à jour directe : l'écriture passe par la fonction versionnée ci-dessous.

create or replace function public.update_workspace_data(p_payload jsonb,p_expected_version bigint)
returns jsonb language plpgsql security definer set search_path=public
as $$
declare current_version bigint; wid uuid;
begin
  select workspace_id into wid from public.workspace_members where user_id=auth.uid() order by created_at limit 1;
  if wid is null then raise exception 'Accès refusé : aucun espace équipe.'; end if;
  select version into current_version from public.workspace_data where workspace_id=wid for update;
  if current_version is null then raise exception 'Espace de données introuvable.'; end if;
  if current_version <> p_expected_version then return jsonb_build_object('ok',false,'version',current_version); end if;
  update public.workspace_data set payload=p_payload,version=version+1,updated_at=now() where workspace_id=wid returning version into current_version;
  return jsonb_build_object('ok',true,'version',current_version);
end; $$;
revoke all on function public.update_workspace_data(jsonb,bigint) from public;
grant execute on function public.update_workspace_data(jsonb,bigint) to authenticated;

-- BOOTSTRAP : remplace l'adresse ci-dessous par l'e-mail exact du propriétaire créé dans Auth > Users.
do $$
declare owner_id uuid; workspace_id uuid;
begin
  select id into owner_id from auth.users where email='OWNER@EXAMPLE.COM' limit 1;
  if owner_id is null then raise exception 'Crée d’abord le compte propriétaire dans Authentication > Users et remplace OWNER@EXAMPLE.COM.'; end if;
  insert into public.workspaces(name) values ('SinoBen') returning id into workspace_id;
  insert into public.workspace_members(workspace_id,user_id,role) values (workspace_id,owner_id,'owner');
  insert into public.workspace_data(workspace_id) values (workspace_id);
  raise notice 'SinoBen workspace_id = %', workspace_id;
end $$;

-- REALTIME : activer les changements sur la table de données pour les appareils connectés.
do $$ begin
  if not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='workspace_data') then
    alter publication supabase_realtime add table public.workspace_data;
  end if;
end $$;

-- INVITER UN COLLABORATEUR : après l'avoir invité dans Authentication > Users,
-- remplace les deux valeurs et exécute cette requête. workspace_id = UUID affiché par le bootstrap.
-- insert into public.workspace_members(workspace_id,user_id,role)
-- select 'COLLER_WORKSPACE_UUID'::uuid,id,'member' from auth.users where email='COLLABORATEUR@EXAMPLE.COM';
