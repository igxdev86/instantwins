-- admin-notify.sql — email the admin every time a new account is created
insert into site_settings (key, value) values ('admin_notify_email','ryan@sm-i.co.uk') on conflict (key) do update set value=excluded.value;
create or replace function trg_mail_admin_join() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare v_to text; v_n bigint;
begin
  select value into v_to from site_settings where key='admin_notify_email';
  if v_to is null or v_to='' then return new; end if;
  select count(*) into v_n from users;
  insert into outbox (user_id, to_email, subject, html) values (new.id, v_to,
    'New sign-up: '||coalesce(new.name,'')||' ('||coalesce(new.acct_no,'')||')',
    '<div style="font-family:Inter,Arial,sans-serif;max-width:560px;margin:0 auto;padding:24px;color:#0B0B10">'
    ||'<p style="font-size:18px;font-weight:900;margin:0 0 12px">New account &mdash; member #'||v_n||'</p>'
    ||'<p><b>'||coalesce(new.name,'')||'</b><br>'||coalesce(new.email,'')||'<br>Account no. '||coalesce(new.acct_no,'')||'</p>'
    ||'<p style="color:#666">Joined '||to_char(now() at time zone 'Europe/London','DD Mon YYYY HH24:MI')||'</p>'
    ||'<p><a href="https://instantwins.co.uk/admin.html#user='||new.id||'">Open in admin</a></p></div>');
  return new;
exception when others then return new;
end $$;
drop trigger if exists t_mail_admin_join on users;
create trigger t_mail_admin_join after insert on users for each row execute function trg_mail_admin_join();
