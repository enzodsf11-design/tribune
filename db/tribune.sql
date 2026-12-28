-- Tribune : comptes, matchs, proches, photos. À exécuter une seule fois sur un projet Supabase neuf.
create schema if not exists prive;
revoke all on schema prive from public;
grant usage on schema prive to authenticated;

create table prive.reglages(id int primary key default 1 check(id=1), code text not null, admin uuid);
insert into prive.reglages(code) values(upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)));

create table public.profils(
  id uuid primary key references auth.users on delete cascade,
  pseudo text not null check(char_length(pseudo) between 1 and 24),
  club text not null default '' check(char_length(club)<=60),
  matchs int not null default 0, stades int not null default 0, pays int not null default 0,
  cree timestamptz not null default now());
create table public.matchs(
  user_id uuid not null references public.profils on delete cascade,
  id text not null check(char_length(id) between 1 and 200),
  data jsonb not null check(jsonb_typeof(data)='object' and pg_column_size(data)<6000),
  cree timestamptz not null default now(),
  primary key(user_id,id));
-- Place, accompagnants, texte : table à part, lisible par son auteur seulement
create table public.notes(
  user_id uuid not null, match_id text not null,
  place text not null default '' check(char_length(place)<=200),
  avec text not null default '' check(char_length(avec)<=300),
  txt text not null default '' check(char_length(txt)<=5000),
  primary key(user_id,match_id),
  foreign key(user_id,match_id) references public.matchs(user_id,id) on delete cascade);
create table public.medias(
  id uuid primary key,
  user_id uuid not null, match_id text not null,
  genre text not null check(genre in('i','v')),
  vis text not null default 'm' check(vis in('m','a','p')),
  chemin text not null unique, mini text unique,
  cree timestamptz not null default now(),
  foreign key(user_id,match_id) references public.matchs(user_id,id) on delete cascade,
  check(starts_with(chemin,user_id::text||'/') and (mini is null or starts_with(mini,user_id::text||'/'))));
create index on public.medias(user_id,match_id);
create table public.liens(
  de uuid not null references public.profils on delete cascade,
  vers uuid not null references public.profils on delete cascade,
  ok boolean not null default false, cree timestamptz not null default now(),
  primary key(de,vers), check(de<>vers));
create unique index liens_paire on public.liens(least(de,vers),greatest(de,vers));
create index on public.liens(vers);
-- Un refus reste invisible pour celui qui a demandé
create table public.refus(
  user_id uuid not null references public.profils on delete cascade,
  de uuid not null references public.profils on delete cascade, primary key(user_id,de));

create function prive.ami(autre uuid) returns boolean language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.liens l where l.ok and ((l.de=(select auth.uid()) and l.vers=autre) or (l.vers=(select auth.uid()) and l.de=autre))) $$;
create function prive.membre() returns boolean language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.profils p where p.id=(select auth.uid())) $$;

alter table public.profils enable row level security;
alter table public.matchs  enable row level security;
alter table public.notes   enable row level security;
alter table public.medias  enable row level security;
alter table public.liens   enable row level security;
alter table public.refus   enable row level security;
alter table prive.reglages enable row level security;

create policy lire on public.profils for select to authenticated using((select prive.membre()));
create policy lire on public.medias for select to authenticated using(user_id=(select auth.uid()) or (vis='p' and (select prive.membre())) or (vis='a' and prive.ami(user_id)));
create policy ajouter on public.medias for insert to authenticated with check(user_id=(select auth.uid()));
create policy changer on public.medias for update to authenticated using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()));
create policy retirer on public.medias for delete to authenticated using(user_id=(select auth.uid()));
create policy lire on public.matchs for select to authenticated using(user_id=(select auth.uid()) or prive.ami(user_id)
  or exists(select 1 from public.medias m where m.user_id=matchs.user_id and m.match_id=matchs.id and m.vis='p'));
create policy ajouter on public.matchs for insert to authenticated with check(user_id=(select auth.uid()));
create policy changer on public.matchs for update to authenticated using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()));
create policy retirer on public.matchs for delete to authenticated using(user_id=(select auth.uid()));
create policy tout on public.notes for all to authenticated using(user_id=(select auth.uid())) with check(user_id=(select auth.uid()));
create policy lire on public.liens for select to authenticated using((select auth.uid()) in(de,vers));
create policy lire on public.refus for select to authenticated using(user_id=(select auth.uid()));

revoke all on public.profils,public.matchs,public.notes,public.medias,public.liens,public.refus from anon,authenticated;
revoke all on prive.reglages from anon,authenticated;
grant select on public.profils,public.liens,public.refus to authenticated;
grant select,insert,update,delete on public.matchs,public.notes to authenticated;
grant select,insert,delete on public.medias to authenticated;
grant update(vis) on public.medias to authenticated;

-- Compteurs du profil
create function prive.compter() returns trigger language plpgsql security definer set search_path='' as $$
declare u uuid:=coalesce(new.user_id,old.user_id);
begin
  update public.profils p set (matchs,stades,pays)=(select count(*),count(distinct m.data#>>'{v,id}'),count(distinct m.data#>>'{v,p}') from public.matchs m where m.user_id=u) where p.id=u;
  return null;
end $$;
create trigger compter after insert or update or delete on public.matchs for each row execute function prive.compter();

-- Inscription : code d'invitation obligatoire, le premier inscrit devient l'hôte
create function prive.avant_inscription() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if upper(btrim(coalesce(new.raw_user_meta_data->>'code','')))<>(select r.code from prive.reglages r) then raise exception 'CODE_INVITATION'; end if;
  new.raw_user_meta_data:=new.raw_user_meta_data-'code';
  return new;
end $$;
create trigger tribune_avant before insert on auth.users for each row execute function prive.avant_inscription();
create function prive.apres_inscription() returns trigger language plpgsql security definer set search_path='' as $$
begin
  insert into public.profils(id,pseudo,club) values(new.id,left(coalesce(nullif(btrim(new.raw_user_meta_data->>'pseudo'),''),'Supporter'),24),left(coalesce(new.raw_user_meta_data->>'club',''),60));
  update prive.reglages set admin=new.id where admin is null;
  return null;
end $$;
create trigger tribune_apres after insert on auth.users for each row execute function prive.apres_inscription();
create function prive.code_si_hote() returns text language sql stable security definer set search_path='' as $$
  select r.code from prive.reglages r where r.admin=(select auth.uid()) $$;

-- Tout ce que la personne connectée a le droit de voir, en un appel
create function public.tout() returns jsonb language sql stable security invoker set search_path='' as $$
 with u as(select auth.uid() i),
 md as(select m.user_id,m.match_id,jsonb_agg(jsonb_build_object('id',m.id,'k',m.genre,'s',m.vis,'c',m.chemin,'n',m.mini,'t',floor(extract(epoch from m.cree)*1000)) order by m.cree,m.id) l from public.medias m group by 1,2)
 select jsonb_build_object(
  'uid',(select i from u),
  'code',prive.code_si_hote(),
  'profils',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'pseudo',p.pseudo,'club',p.club,'matchs',p.matchs,'stades',p.stades,'pays',p.pays)) from public.profils p),'[]'),
  'liens',coalesce((select jsonb_agg(jsonb_build_object('de',l.de,'vers',l.vers,'ok',l.ok)) from public.liens l),'[]'),
  'refus',coalesce((select jsonb_agg(r.de) from public.refus r),'[]'),
  'matchs',coalesce((select jsonb_agg(jsonb_build_object('u',a.user_id,'id',a.id,'m',a.data,'l',coalesce(md.l,'[]'),
      'n',(select jsonb_build_object('place',n.place,'avec',n.avec,'txt',n.txt) from public.notes n where n.user_id=a.user_id and n.match_id=a.id)))
    from public.matchs a left join md on md.user_id=a.user_id and md.match_id=a.id),'[]')) $$;

create function public.enregistrer(p_id text,p_data jsonb,p_notes jsonb) returns void language plpgsql security invoker set search_path='' as $$
begin
  insert into public.matchs(user_id,id,data) values(auth.uid(),p_id,p_data-'place'-'avec'-'txt'-'media') on conflict(user_id,id) do update set data=excluded.data;
  insert into public.notes(user_id,match_id,place,avec,txt) values(auth.uid(),p_id,coalesce(p_notes->>'place',''),coalesce(p_notes->>'avec',''),coalesce(p_notes->>'txt',''))
   on conflict(user_id,match_id) do update set place=excluded.place,avec=excluded.avec,txt=excluded.txt;
end $$;
create function public.effacer(p_id text) returns void language sql security invoker set search_path='' as $$
  delete from public.matchs where user_id=(select auth.uid()) and id=p_id $$;
create function public.ajouter_media(p_id uuid,p_match text,p_genre text,p_vis text,p_chemin text,p_mini text) returns void language sql security invoker set search_path='' as $$
  insert into public.medias(id,user_id,match_id,genre,vis,chemin,mini) values(p_id,auth.uid(),p_match,p_genre,p_vis,p_chemin,p_mini) on conflict(id) do nothing $$;
create function public.voir_media(p_id uuid,p_vis text) returns void language sql security invoker set search_path='' as $$
  update public.medias set vis=p_vis where id=p_id and user_id=(select auth.uid()) $$;
create function public.retirer_media(p_id uuid) returns void language sql security invoker set search_path='' as $$
  delete from public.medias where id=p_id and user_id=(select auth.uid()) $$;

create function public.profil(p_pseudo text,p_club text) returns void language sql security definer set search_path='' as $$
  update public.profils set pseudo=left(btrim(p_pseudo),24),club=left(btrim(coalesce(p_club,'')),60) where id=(select auth.uid()) $$;
-- Demander, ou accepter si l'autre a déjà demandé
create function public.demander(p_qui uuid) returns text language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid();
begin
  if u is null or not prive.membre() then raise exception 'NON_CONNECTE'; end if;
  delete from public.refus where user_id=u and de=p_qui;
  update public.liens set ok=true where de=p_qui and vers=u;
  if found then return 'ami'; end if;
  insert into public.liens(de,vers) values(u,p_qui) on conflict do nothing;
  return 'envoye';
end $$;
create function public.refuser(p_qui uuid) returns void language sql security definer set search_path='' as $$
  insert into public.refus(user_id,de) select (select auth.uid()),l.de from public.liens l where l.de=p_qui and l.vers=(select auth.uid()) and not l.ok on conflict do nothing $$;
create function public.retirer(p_qui uuid) returns void language sql security definer set search_path='' as $$
  delete from public.liens where (de=(select auth.uid()) and vers=p_qui) or (vers=(select auth.uid()) and de=p_qui) $$;
create function public.supprimer_compte() returns void language sql security definer set search_path='' as $$
  delete from auth.users where id=(select auth.uid()) $$;

revoke execute on all functions in schema public from public,anon;
revoke execute on all functions in schema prive from public,anon;
grant execute on all functions in schema public to authenticated;
grant execute on function prive.ami(uuid),prive.membre(),prive.code_si_hote() to authenticated;

-- Fichiers : espace fermé, lecture selon la visibilité de la photo
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('souvenirs','souvenirs',false,41943040,array['image/jpeg','video/mp4']);
create policy tribune_lire on storage.objects for select to authenticated using(bucket_id='souvenirs' and ((storage.foldername(name))[1]=(select auth.uid())::text
  or exists(select 1 from public.medias m where m.chemin=objects.name or m.mini=objects.name)));
create policy tribune_ajouter on storage.objects for insert to authenticated with check(bucket_id='souvenirs' and (storage.foldername(name))[1]=(select auth.uid())::text and (select prive.membre()));
create policy tribune_retirer on storage.objects for delete to authenticated using(bucket_id='souvenirs' and (storage.foldername(name))[1]=(select auth.uid())::text);

-- Place prise par les photos et vidéos : réponse pour l'hôte seulement
create function public.place() returns jsonb language sql stable security definer set search_path='' as $$
  select jsonb_build_object('o',coalesce(sum((o.metadata->>'size')::bigint),0),'n',(select count(*) from public.medias))
  from storage.objects o where o.bucket_id='souvenirs' having exists(select 1 from prive.reglages r where r.admin=(select auth.uid())) $$;
revoke execute on function public.place() from public,anon;
grant execute on function public.place() to authenticated;
