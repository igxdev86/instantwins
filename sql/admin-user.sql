-- admin-user.sql — one player's full picture for the admin profile page.
create or replace function iw_admin_user(p_token uuid, p_ref text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users%rowtype; v jsonb;
begin
  perform iw_admin(p_token);
  select * into u from users where id::text=p_ref or lower(email)=lower(trim(p_ref)) or upper(acct_no)=upper(trim(p_ref)) limit 1;
  if not found then raise exception 'no account matches %', p_ref; end if;
  select jsonb_build_object(
    'id',u.id,'name',u.name,'email',u.email,'acct_no',u.acct_no,'dob',u.dob,'age',extract(year from age(u.dob))::int,'joined',u.created_at,'county',u.county,
    'is_admin',u.is_admin,'closed_at',u.closed_at,'close_reason',u.close_reason,'excluded_until',u.excluded_until,'marketing_ok',u.marketing_ok,'publish_wins',u.publish_wins,'ref_code',u.ref_code,'terms_version',u.terms_version,
    'daily_limit_p',u.daily_limit_p,'pending_limit_p',u.pending_limit_p,'monthly_limit_p',u.monthly_limit_p,'pending_mlimit_p',u.pending_mlimit_p,
    'balance_p',iw_balance(u.id),
    'deposited_p',coalesce((select sum(delta_p) from ledger where user_id=u.id and (reason like 'Card deposit%' or reason like 'Bank deposit%' or reason like 'deposit %')),0),
    'card_deposits',(select count(*) from card_payments where user_id=u.id and status='paid'),
    'spent_p',coalesce((select -sum(delta_p) from ledger where user_id=u.id and delta_p<0 and (reason like 'Million Round: %' or reason like 'buy %')),0),
    'won_p',coalesce((select sum(delta_p) from ledger where user_id=u.id and reason like 'win %'),0),
    'withdrawn_p',coalesce((select sum(amount_p) from withdrawals where user_id=u.id and status='paid'),0),
    'withdraw_pending_p',coalesce((select sum(amount_p) from withdrawals where user_id=u.id and status='pending'),0),
    'credits_p',coalesce((select sum(delta_p) from ledger where user_id=u.id and delta_p>0 and reason not like 'win %' and reason not like 'Card deposit%' and reason not like 'Bank deposit%' and reason not like 'deposit %' and reason not like 'withdrawal%'),0),
    'spent_today_p',coalesce((select -sum(delta_p) from ledger where user_id=u.id and delta_p<0 and (reason like 'Million Round: %' or reason like 'buy %') and created_at > date_trunc('day', now() at time zone 'Europe/London') at time zone 'Europe/London'),0),
    'spent_30d_p',coalesce((select -sum(delta_p) from ledger where user_id=u.id and delta_p<0 and (reason like 'Million Round: %' or reason like 'buy %') and created_at > now()-interval '30 days'),0),
    'tickets',(select count(*) from allocation a join pools p on p.id=a.pool_id where p.game='MIL' and a.claimed_by=u.id::text),
    'unrevealed',(select count(*) from allocation a join pools p on p.id=a.pool_id where p.game='MIL' and a.claimed_by=u.id::text and not a.revealed),
    'winning_tickets',(select count(*) from allocation a join pools p on p.id=a.pool_id where p.game='MIL' and a.claimed_by=u.id::text and a.revealed and a.prize_p>0),
    'biggest_win_p',coalesce((select max(a.prize_p) from allocation a join pools p on p.id=a.pool_id where p.game='MIL' and a.claimed_by=u.id::text and a.revealed),0),
    'free_entries',(select count(*) from postal_log where user_id=u.id and status='accepted'),
    'welcome_tickets',(select count(*) from ledger where user_id=u.id and reason like 'Welcome: %'),
    'buys',(select count(*) from ledger where user_id=u.id and (reason like 'Million Round: %' or reason like 'buy %')),
    'first_buy',(select min(created_at) from ledger where user_id=u.id and (reason like 'Million Round: %' or reason like 'buy %')),
    'last_buy',(select max(created_at) from ledger where user_id=u.id and (reason like 'Million Round: %' or reason like 'buy %')),
    'last_active',greatest((select max(created_at) from ledger where user_id=u.id),(select max(created_at) from sessions where user_id=u.id),(select max(claimed_at) from allocation where claimed_by=u.id::text)),
    'sessions_30d',(select count(*) from sessions where user_id=u.id and created_at > now()-interval '30 days'),
    'messages',(select count(*) from messages where user_id=u.id),
    'days_active',(select count(distinct (created_at at time zone 'Europe/London')::date) from ledger where user_id=u.id and (reason like 'Million Round: %' or reason like 'buy %')),
    'ledger',coalesce((select jsonb_agg(jsonb_build_object('at',l.created_at,'delta_p',l.delta_p,'reason',l.reason) order by l.created_at desc) from (select * from ledger where user_id=u.id order by created_at desc limit 60) l),'[]'::jsonb),
    'withdrawals',coalesce((select jsonb_agg(jsonb_build_object('id',w.id,'amount_p',w.amount_p,'status',w.status,'at',w.created_at,'name',w.account_name,'last4',right(w.account_no,4)) order by w.created_at desc) from withdrawals w where w.user_id=u.id),'[]'::jsonb),
    'cards',coalesce((select jsonb_agg(jsonb_build_object('ref',c.ref,'amount_p',c.amount_p,'status',c.status,'at',c.created_at) order by c.created_at desc) from (select * from card_payments where user_id=u.id order by created_at desc limit 20) c),'[]'::jsonb),
    'daily',coalesce((select jsonb_agg(jsonb_build_object('d',d.d,'spent_p',d.s,'won_p',d.w) order by d.d) from (select (created_at at time zone 'Europe/London')::date d, coalesce(-sum(delta_p) filter (where delta_p<0 and (reason like 'Million Round: %' or reason like 'buy %')),0) s, coalesce(sum(delta_p) filter (where reason like 'win %'),0) w from ledger where user_id=u.id and created_at > now()-interval '30 days' group by 1) d),'[]'::jsonb)
  ) into v;
  return v;
end $$;
grant execute on function iw_admin_user(uuid,text) to service_role;
notify pgrst, 'reload schema';
