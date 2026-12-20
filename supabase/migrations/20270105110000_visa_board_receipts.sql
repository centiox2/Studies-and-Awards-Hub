-- The visa board and payment receipts.
--
-- * visa_board: every open visa task the caller may see (the same
--   can_see_task rule as the task lists), soonest due first (no due day
--   last), at most 1000, so the board doesn't download every open task to
--   find the visa ones.
-- * payment_receipts / receipt_issue: receipt numbers, handed out here so
--   every device gets the same number for the same payment and no two
--   receipts share one. Numbers come from a one-row counter, so they run
--   1, 2, 3… with no gaps. Asking again for a payment whose amount hasn't
--   changed returns its number; once the amount was changed, the next
--   receipt gets a new number and says which one it replaces. Refunds get
--   none.

create or replace function public.visa_board(p_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  me bigint := private.token_user(p_token);
begin
  perform private.require_page(p_token, 'dailyReports');
  return coalesce((
    select jsonb_agg(private.report_json(r)
             order by r.due_date nulls last, r.id)
      from (
        select * from public.activity_reports r
         where jsonb_typeof(r.visa) = 'object' and r.visa <> '{}'::jsonb
           and (r.status <> 'done' or r.review = 'returned')
           and private.can_see_task(me, r)
         order by r.due_date nulls last, r.id
         limit 1000
      ) r), '[]'::jsonb);
end $function$;
revoke all on function public.visa_board(text) from public, anon, authenticated;
grant execute on function public.visa_board(text) to anon, authenticated;

-- One row per receipt. A number is never reused, and rows are kept even
-- if the payment is later removed, so a printed receipt can always be
-- traced. A payment has more than one only when its amount was changed
-- after a receipt was made (the newest is the current one).
create table if not exists private.payment_receipts (
  receipt_no bigint primary key,
  revenue_id bigint not null,
  amount_cents bigint not null,
  currency text not null default '',
  replaces bigint references private.payment_receipts (receipt_no),
  issued_by bigint references private.app_users (id) on delete set null,
  issued_at timestamptz not null default now()
);
create index if not exists payment_receipts_revenue
  on private.payment_receipts (revenue_id, receipt_no desc);
alter table private.payment_receipts enable row level security;
revoke all on private.payment_receipts from public, anon, authenticated;

-- The last receipt number given (one row). Taken with
-- "update … set n = n + 1 returning n" in the same transaction as the
-- receipt row, so a number is only used up by a receipt that is kept.
create table if not exists private.receipt_counter (
  id boolean primary key default true check (id),
  n bigint not null default 0
);
insert into private.receipt_counter (id, n) values (true, 0)
  on conflict (id) do nothing;
alter table private.receipt_counter enable row level security;
revoke all on private.receipt_counter from public, anon, authenticated;

drop function if exists public.receipt_issue(text, bigint);

-- The receipt for payment [p_revenue] of [p_amount_cents] (what the app
-- shows) in [p_currency] (the label printed before amounts). For people
-- who see transactions; the payment must have reached the online database
-- with that amount ('not_synced' when the app and the database disagree)
-- and not be a refund. The payment's newest receipt is returned when its
-- amount is the same; otherwise the next number is given, replacing the
-- old one. Returns {no, revenue_id, amount_cents, currency, replaces,
-- issued_at, issued_by_name}.
create or replace function public.receipt_issue(
  p_token text, p_revenue bigint, p_amount_cents bigint, p_currency text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  me bigint := private.token_user(p_token);
  v_amount bigint;
  v_no bigint;
  rec private.payment_receipts;
begin
  if not private.token_sees_money(p_token) then
    raise exception 'not_allowed' using errcode = '42501';
  end if;
  select amount_cents into v_amount
    from public.revenue_entries where id = p_revenue;
  if v_amount is null then
    raise exception 'unknown_payment' using errcode = '22023';
  end if;
  if v_amount < 0 then
    raise exception 'refund_no_receipt' using errcode = '22023';
  end if;
  if p_amount_cents is distinct from v_amount then
    raise exception 'not_synced' using errcode = '22023';
  end if;
  -- One receipt at a time: two people asking for the same payment get the
  -- same number, and the counter is never raced.
  perform pg_advisory_xact_lock(hashtext('private.payment_receipts'));
  select * into rec from private.payment_receipts
   where revenue_id = p_revenue
   order by receipt_no desc limit 1;
  if rec.receipt_no is null or rec.amount_cents <> v_amount then
    update private.receipt_counter set n = n + 1 where id returning n into v_no;
    insert into private.payment_receipts
        (receipt_no, revenue_id, amount_cents, currency, replaces, issued_by)
      values (v_no, p_revenue, v_amount,
              left(trim(coalesce(p_currency, '')), 8), rec.receipt_no, me)
      returning * into rec;
  end if;
  return jsonb_build_object(
    'no', rec.receipt_no,
    'revenue_id', rec.revenue_id,
    'amount_cents', rec.amount_cents,
    'currency', rec.currency,
    'replaces', rec.replaces,
    'issued_at', rec.issued_at,
    'issued_by_name',
      coalesce((select full_name from private.app_users where id = rec.issued_by), ''));
end $function$;
revoke all on function public.receipt_issue(text, bigint, bigint, text)
  from public, anon, authenticated;
grant execute on function public.receipt_issue(text, bigint, bigint, text)
  to anon, authenticated;
