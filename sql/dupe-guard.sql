-- dupe-guard.sql — track IPs/devices, block duplicate registrations, admin duplicates report
alter table users add column if not exists signup_ip text, add column if not exists last_ip text, add column if not exists device_id text, add column if not exists last_seen timestamptz;
create table if not exists ip_log (id bigserial primary key, user_id uuid not null, ip text, device_id text, kind text not null, created_at timestamptz not null default now());
create index if not exists ip_log_ip on ip_log(ip); create index if not exists ip_log_user on ip_log(user_id); create index if not exists ip_log_dev on ip_log(device_id);
alter table ip_log enable row level security;
insert into site_settings (key, value) values ('dupe_ip_days','30') on conflict (key) do nothing;

-- raises if this ip/device already registered an open account
create or replace function iw_dupe_check(p_ip text, p_dev text) returns void language plpgsql security definer set search_path = public, extensions as $$
declare v_days int := coalesce((select value::int from site_settings where key='dupe_ip_days'),30);
begin
  if nullif(p_dev,'') is not null and exists (select 1 from users u where u.device_id=p_dev and u.closed_at is null) then
    raise exception 'an account has already been registered on this device — one account per person. Sign in instead, or email support@instantwins.co.uk';
  end if;
  if nullif(p_ip,'') is not null and p_ip <> '0.0.0.0' and exists (select 1 from users u where u.signup_ip=p_ip and u.closed_at is null and u.created_at > now() - (v_days||' days')::interval) then
    raise exception 'an account has already been registered from this connection — one account per person. Sign in instead, or email support@instantwins.co.uk';
  end if;
end $$;

create or replace function public.iw_signup(p_email text, p_pass text, p_name text, p_dob date, p_ref text default null, p_ip text default null, p_dev text default null) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare v_id uuid; v_tok uuid; v_ref text;
begin
  if length(trim(p_email)) < 5 or position('@' in p_email)=0 then raise exception 'valid email required'; end if;
  if length(p_pass) < 8 then raise exception 'password must be at least 8 characters'; end if;
  if length(trim(p_name)) < 2 then raise exception 'name required'; end if;
  if p_dob > (current_date - interval '18 years') then raise exception 'you must be 18 or over'; end if;
  if exists (select 1 from users where lower(email)=lower(trim(p_email))) then raise exception 'an account with that email already exists'; end if;
  perform iw_dupe_check(p_ip, p_dev);
  select code into v_ref from affiliates where lower(code)=lower(trim(coalesce(p_ref,''))) and status='active';
  insert into users (email, pass, name, dob, ref_code, gb_resident, terms_version, signup_ip, last_ip, device_id, last_seen)
  values (trim(p_email), crypt(p_pass, gen_salt('bf')), trim(p_name), p_dob, v_ref, true, (select value from site_settings where key='terms_version'), nullif(p_ip,''), nullif(p_ip,''), nullif(p_dev,''), now())
  returning id into v_id;
  insert into ip_log (user_id, ip, device_id, kind) values (v_id, nullif(p_ip,''), nullif(p_dev,''), 'signup');
  insert into sessions (user_id) values (v_id) returning token into v_tok;
  return jsonb_build_object('token',v_tok,'name',trim(p_name),'email',trim(p_email),'is_admin',false,'balance_p',iw_balance(v_id));
end $$;
drop function if exists public.iw_signup(text,text,text,date,text);

create or replace function public.iw_login(p_email text, p_pass text, p_ip text default null, p_dev text default null) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users%rowtype; v_tok uuid;
begin
  select * into u from users where lower(email)=lower(trim(p_email));
  if not found or u.pass <> crypt(p_pass, u.pass) then raise exception 'wrong email or password'; end if;
  if u.closed_at is not null then raise exception 'this account is closed — email support@instantwins.co.uk if you think that is wrong'; end if;
  update users set last_ip=coalesce(nullif(p_ip,''),last_ip), device_id=coalesce(device_id,nullif(p_dev,'')), last_seen=now() where id=u.id;
  insert into ip_log (user_id, ip, device_id, kind) values (u.id, nullif(p_ip,''), nullif(p_dev,''), 'login');
  insert into sessions (user_id) values (u.id) returning token into v_tok;
  return jsonb_build_object('token', v_tok, 'name', u.name, 'email', u.email, 'is_admin', u.is_admin, 'balance_p', iw_balance(u.id));
end $$;
drop function if exists public.iw_login(text,text);

create or replace function public.iw_code_request(p_email text, p_ip text default null, p_dev text default null) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare v_email text; v_uid uuid; v_code text; v_new boolean := false;
begin
  v_email := lower(trim(p_email));
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'enter a valid email'; end if;
  if (select count(*) from login_codes where email=v_email and created_at > now()-interval '10 minutes') >= 5 then raise exception 'too many codes — wait a few minutes'; end if;
  select id into v_uid from users where lower(email)=v_email;
  if v_uid is null then
    perform iw_dupe_check(p_ip, p_dev);
    insert into users (email, pass, name, signup_ip, last_ip, device_id, last_seen) values (v_email, null, '', nullif(p_ip,''), nullif(p_ip,''), nullif(p_dev,''), now()) returning id into v_uid; v_new := true;
    insert into ip_log (user_id, ip, device_id, kind) values (v_uid, nullif(p_ip,''), nullif(p_dev,''), 'signup');
  end if;
  v_code := lpad((floor(random()*1000000))::int::text, 6, '0');
  insert into login_codes (email, code) values (v_email, v_code);
  perform iw_mail(v_uid, v_code||' is your InstantWins sign-in code', '<p>Enter this code to sign in. It works for 10 minutes.</p><p><code>'||v_code||'</code></p><p>If you did not ask for it, ignore this email.</p>');
  return jsonb_build_object('ok',true,'new',v_new);
end $$;
drop function if exists public.iw_code_request(text);

-- admin: clusters of accounts sharing an IP, a device, or a name
create or replace function iw_admin_dupes(p_token uuid) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
begin
  perform iw_admin(p_token);
  return jsonb_build_object(
    'by_ip', coalesce((select jsonb_agg(x order by n desc) from (
        select ip as key, count(distinct user_id) n, jsonb_agg(distinct jsonb_build_object('id',u.id,'email',u.email,'name',u.name,'acct',u.acct_no,'joined',u.created_at::date,'bal',iw_balance(u.id),'closed',u.closed_at is not null)) users
        from ip_log l join users u on u.id=l.user_id where l.ip is not null and l.ip<>'0.0.0.0' group by ip having count(distinct user_id)>1 limit 100) x),'[]'::jsonb),
    'by_device', coalesce((select jsonb_agg(x order by n desc) from (
        select device_id as key, count(*) n, jsonb_agg(jsonb_build_object('id',u.id,'email',u.email,'name',u.name,'acct',u.acct_no,'joined',u.created_at::date,'bal',iw_balance(u.id),'closed',u.closed_at is not null)) users
        from users u where device_id is not null group by device_id having count(*)>1 limit 100) x),'[]'::jsonb),
    'by_name', coalesce((select jsonb_agg(x order by n desc) from (
        select lower(regexp_replace(name,'\s+',' ','g')) as key, count(*) n, jsonb_agg(jsonb_build_object('id',u.id,'email',u.email,'name',u.name,'acct',u.acct_no,'joined',u.created_at::date,'bal',iw_balance(u.id),'closed',u.closed_at is not null,'ip',u.signup_ip)) users
        from users u where length(trim(coalesce(name,'')))>3 group by 1 having count(*)>1 limit 100) x),'[]'::jsonb));
end $$;
grant execute on function iw_admin_dupes(uuid), iw_dupe_check(text,text) to service_role;
notify pgrst, 'reload schema';
