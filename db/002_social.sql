-- Social : profils complets, j'aime, commentaires
alter table public.profils
  add column bio text not null default '' check(char_length(bio)<=120),
  add column photo text check(photo is null or starts_with(photo,id::text||'/')),
  add column couv text check(char_length(couv)<=120);
create table public.jaimes(
  user_id uuid not null, match_id text not null,
  qui uuid not null references public.profils on delete cascade,
  cree timestamptz not null default now(),
  primary key(user_id,match_id,qui),
  foreign key(user_id,match_id) references public.matchs(user_id,id) on delete cascade);
create index on public.jaimes(qui);
create table public.commentaires(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null, match_id text not null,
  qui uuid not null references public.profils on delete cascade,
  txt text not null check(char_length(btrim(txt)) between 1 and 300),
  cree timestamptz not null default now(),
  foreign key(user_id,match_id) references public.matchs(user_id,id) on delete cascade);
create index on public.commentaires(user_id,match_id);
create index on public.commentaires(qui);
alter table public.jaimes enable row level security;
alter table public.commentaires enable row level security;
-- On voit et on réagit seulement sous un match que l'on a le droit de voir
create policy lire on public.jaimes for select to authenticated using(exists(select 1 from public.matchs m where m.user_id=jaimes.user_id and m.id=jaimes.match_id));
create policy ajouter on public.jaimes for insert to authenticated with check(qui=(select auth.uid()) and exists(select 1 from public.matchs m where m.user_id=jaimes.user_id and m.id=jaimes.match_id));
create policy retirer on public.jaimes for delete to authenticated using(qui=(select auth.uid()));
create policy lire on public.commentaires for select to authenticated using(exists(select 1 from public.matchs m where m.user_id=commentaires.user_id and m.id=commentaires.match_id));
create policy ajouter on public.commentaires for insert to authenticated with check(qui=(select auth.uid()) and exists(select 1 from public.matchs m where m.user_id=commentaires.user_id and m.id=commentaires.match_id));
create policy retirer on public.commentaires for delete to authenticated using((select auth.uid()) in(qui,user_id));
revoke all on public.jaimes,public.commentaires from anon,authenticated;
grant select,insert,delete on public.jaimes,public.commentaires to authenticated;

create or replace function public.tout() returns jsonb language sql stable security invoker set search_path='' as $$
 with u as(select auth.uid() i),
 md as(select m.user_id,m.match_id,jsonb_agg(jsonb_build_object('id',m.id,'k',m.genre,'s',m.vis,'c',m.chemin,'n',m.mini,'t',floor(extract(epoch from m.cree)*1000)) order by m.cree,m.id) l from public.medias m group by 1,2)
 select jsonb_build_object(
  'uid',(select i from u),
  'code',prive.code_si_hote(),
  'profils',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'pseudo',p.pseudo,'club',p.club,'bio',p.bio,'photo',p.photo,'couv',p.couv,'matchs',p.matchs,'stades',p.stades,'pays',p.pays)) from public.profils p),'[]'),
  'liens',coalesce((select jsonb_agg(jsonb_build_object('de',l.de,'vers',l.vers,'ok',l.ok)) from public.liens l),'[]'),
  'refus',coalesce((select jsonb_agg(r.de) from public.refus r),'[]'),
  'jaimes',coalesce((select jsonb_agg(jsonb_build_object('u',j.user_id,'m',j.match_id,'qui',j.qui)) from public.jaimes j),'[]'),
  'coms',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'u',c.user_id,'m',c.match_id,'qui',c.qui,'txt',c.txt,'t',floor(extract(epoch from c.cree)*1000))) from public.commentaires c),'[]'),
  'matchs',coalesce((select jsonb_agg(jsonb_build_object('u',a.user_id,'id',a.id,'m',a.data,'l',coalesce(md.l,'[]'),
      'n',(select jsonb_build_object('place',n.place,'avec',n.avec,'txt',n.txt) from public.notes n where n.user_id=a.user_id and n.match_id=a.id)))
    from public.matchs a left join md on md.user_id=a.user_id and md.match_id=a.id),'[]')) $$;

create function public.aimer(p_qui uuid,p_match text,p_oui boolean) returns void language plpgsql security invoker set search_path='' as $$
begin
  if p_oui then insert into public.jaimes(user_id,match_id,qui) values(p_qui,p_match,auth.uid()) on conflict do nothing;
  else delete from public.jaimes where user_id=p_qui and match_id=p_match and qui=auth.uid(); end if;
end $$;
create function public.commenter(p_qui uuid,p_match text,p_txt text) returns void language sql security invoker set search_path='' as $$
  insert into public.commentaires(user_id,match_id,qui,txt) values(p_qui,p_match,auth.uid(),btrim(p_txt)) $$;
create function public.retirer_com(p_id uuid) returns void language sql security invoker set search_path='' as $$
  delete from public.commentaires where id=p_id $$;
create function public.profil(p_pseudo text,p_club text,p_bio text,p_couv text) returns void language sql security definer set search_path='' as $$
  update public.profils set pseudo=left(btrim(p_pseudo),24),club=left(btrim(coalesce(p_club,'')),60),bio=left(btrim(coalesce(p_bio,'')),120),couv=nullif(left(p_couv,120),'') where id=(select auth.uid()) $$;
create function public.photo_profil(p_photo text) returns void language sql security definer set search_path='' as $$
  update public.profils set photo=p_photo where id=(select auth.uid()) $$;
revoke execute on function public.aimer(uuid,text,boolean),public.commenter(uuid,text,text),public.retirer_com(uuid),public.profil(text,text,text,text),public.photo_profil(text) from public,anon;
grant execute on function public.aimer(uuid,text,boolean),public.commenter(uuid,text,text),public.retirer_com(uuid),public.profil(text,text,text,text),public.photo_profil(text) to authenticated;

-- Les photos de profil sont visibles par tous les membres
drop policy tribune_lire on storage.objects;
create policy tribune_lire on storage.objects for select to authenticated using(bucket_id='souvenirs' and ((storage.foldername(name))[1]=(select auth.uid())::text
  or exists(select 1 from public.medias m where m.chemin=objects.name or m.mini=objects.name)
  or exists(select 1 from public.profils p where p.photo=objects.name)));
