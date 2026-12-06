-- close-account.sql — admin "Close an account" + confirmation email on every closure (admin or self-service).
create or replace function iw_admin_close_account(p_token uuid, p_ref text, p_reason text default '') returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users%rowtype;
begin
  perform iw_admin(p_token);
  select * into u from users where lower(email)=lower(trim(p_ref)) or upper(acct_no)=upper(trim(p_ref)) limit 1;
  if not found then raise exception 'no account matches %', p_ref; end if;
  if u.closed_at is not null then raise exception 'already closed on %', to_char(u.closed_at,'DD Mon YYYY'); end if;
  update users set closed_at=now(), close_reason=nullif(trim(p_reason),'') where id=u.id;
  delete from sessions where user_id=u.id;
  return jsonb_build_object('closed',true,'name',u.name,'email',u.email,'balance_p',iw_balance(u.id));
end $$;
alter table users add column if not exists close_reason text;
grant execute on function iw_admin_close_account(uuid,text,text) to service_role;

create or replace function trg_mail_closed() returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare v_bal int; v_why text;
begin
  if new.closed_at is null or old.closed_at is not null then return new; end if;
  v_bal := iw_balance(new.id); v_why := nullif(trim(coalesce(new.close_reason,'')),'');
  perform iw_mail(new.id,'Your InstantWins account is closed',
    '<p>Hi '||split_part(coalesce(new.name,'there'),' ',1)||', this confirms that your InstantWins account <b>'||coalesce(new.acct_no,'')||'</b> was closed on '||to_char(now() at time zone 'Europe/London','DD Month YYYY')||case when v_why is not null then ' ('||v_why||')' else '' end||'.</p>'
    ||'<p>You have been signed out on every device. No further tickets can be bought or revealed on this account and no marketing will be sent to you.</p>'
    ||case when v_bal > 0 then '<p>Your remaining balance of <b>'||to_char(v_bal/100.0,'FM£999,990.00')||'</b> will be paid to you by bank transfer. Reply to this email with the account name, sort code and account number you would like it sent to.</p>' else '' end
    ||'<p>Any unopened tickets stay in the round and are opened automatically when it closes; any prize they hold is paid to you in the same way.</p>'
    ||'<p>If you did not ask for this, or you would like the account reopened, reply to this email and we will help.</p>');
  update users set marketing_ok=false where id=new.id;
  return new;
end $$;
drop trigger if exists mail_closed on users;
create trigger mail_closed after update of closed_at on users for each row execute function trg_mail_closed();
notify pgrst, 'reload schema';

-- password sign-in must refuse a closed account (the code sign-in already did)
create or replace function iw_login(p_email text, p_pass text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users%rowtype; v_tok uuid;
begin
  select * into u from users where lower(email)=lower(trim(p_email));
  if not found or u.pass <> crypt(p_pass, u.pass) then raise exception 'wrong email or password'; end if;
  if u.closed_at is not null then raise exception 'this account is closed — email support@instantwins.co.uk if you think that is wrong'; end if;
  insert into sessions (user_id) values (u.id) returning token into v_tok;
  return jsonb_build_object('token', v_tok, 'name', u.name, 'email', u.email, 'is_admin', u.is_admin, 'balance_p', iw_balance(u.id));
end $$;
-- the player's own "close my account" button also sends the confirmation (via the trigger) and takes a reason
create or replace function iw_close_account(p_token uuid) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users%rowtype;
begin
  u := iw_user(p_token);
  update users set closed_at = now(), close_reason = 'at your request' where id = u.id and closed_at is null;
  delete from sessions where user_id = u.id;
  return jsonb_build_object('closed', true);
end $$;
notify pgrst, 'reload schema';
