-- content.sql — admin content studio library
create table if not exists content_pieces (
  id bigserial primary key, kind text not null, title text not null, standfirst text, body_md text not null, body_html text not null,
  link_url text, anchor text, params jsonb, created_at timestamptz not null default now());
alter table content_pieces enable row level security;
create or replace function iw_admin_ok(p_token uuid) returns boolean language plpgsql security definer set search_path = public, extensions as $$
begin perform iw_admin(p_token); return true; exception when others then return false; end $$;
create or replace function iw_admin_content_save(p_token uuid, p_kind text, p_title text, p_standfirst text, p_md text, p_html text, p_url text, p_anchor text, p_params jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare v_id bigint;
begin
  perform iw_admin(p_token);
  insert into content_pieces (kind,title,standfirst,body_md,body_html,link_url,anchor,params) values (p_kind,p_title,p_standfirst,p_md,p_html,p_url,p_anchor,p_params) returning id into v_id;
  return jsonb_build_object('id',v_id);
end $$;
create or replace function iw_admin_content_list(p_token uuid) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
begin
  perform iw_admin(p_token);
  return coalesce((select jsonb_agg(jsonb_build_object('id',id,'kind',kind,'title',title,'standfirst',standfirst,'body_md',body_md,'body_html',body_html,'link_url',link_url,'anchor',anchor,'params',params,'created_at',created_at) order by created_at desc) from (select * from content_pieces order by created_at desc limit 100) c),'[]'::jsonb);
end $$;
create or replace function iw_admin_content_delete(p_token uuid, p_id bigint) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
begin perform iw_admin(p_token); delete from content_pieces where id=p_id; return jsonb_build_object('ok',true); end $$;
create or replace function iw_admin_content_email(p_token uuid, p_id bigint) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u users%rowtype; c content_pieces%rowtype;
begin
  u := iw_user(p_token); perform iw_admin(p_token);
  select * into c from content_pieces where id=p_id; if not found then raise exception 'not found'; end if;
  perform iw_mail(u.id, '[Content] '||c.title, '<h2>'||c.title||'</h2><p><i>'||coalesce(c.standfirst,'')||'</i></p>'||c.body_html||'<hr><p style="font-size:12px;color:#888">Markdown:</p><pre style="white-space:pre-wrap;font-size:12px">'||replace(replace(c.body_md,'&','&amp;'),'<','&lt;')||'</pre>');
  return jsonb_build_object('ok',true);
end $$;
grant execute on function iw_admin_ok(uuid), iw_admin_content_save(uuid,text,text,text,text,text,text,text,jsonb), iw_admin_content_list(uuid), iw_admin_content_delete(uuid,bigint), iw_admin_content_email(uuid,bigint) to service_role;
notify pgrst, 'reload schema';
