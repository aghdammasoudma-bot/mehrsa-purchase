CREATE OR REPLACE FUNCTION public.delete_purchase_request(p_request_id text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_profile public.user_profiles%rowtype;
    v_row public.pr_requests%rowtype;
    v_count bigint;
BEGIN
    SELECT * INTO v_profile FROM public.user_profiles
    WHERE user_id = auth.uid() AND is_active = true;
    IF NOT FOUND THEN RAISE EXCEPTION 'پروفایل فعال یافت نشد.'; END IF;
    PERFORM pg_advisory_xact_lock(hashtext('public.pr_requests.numbering')::bigint);
    SELECT * INTO v_row FROM public.pr_requests
    WHERE id = p_request_id FOR UPDATE;
    IF NOT FOUND THEN RETURN false; END IF;
    IF NOT (v_profile.role = 'admin' OR
        (v_row.created_by = auth.uid()
         AND v_profile.role IN ('tech','maintenance')
         AND v_row.payload->>'status' IN ('draft','planner_rejected','admin_rejected'))) THEN
        RAISE EXCEPTION 'اجازه حذف این درخواست را ندارید.';
    END IF;
    DELETE FROM public.pr_requests WHERE id = p_request_id;
    WITH numbered AS (
        SELECT id,row_number() OVER (ORDER BY substring(id from '[0-9]+$')::integer,id) rn
        FROM public.pr_requests
    )
    UPDATE public.pr_requests r
       SET id='__PR_TMP__'||lpad(numbered.rn::text,8,'0'),
           payload=jsonb_set(r.payload,'{id}',
                    to_jsonb('__PR_TMP__'||lpad(numbered.rn::text,8,'0')),true)
      FROM numbered WHERE r.id=numbered.id;
    UPDATE public.pr_requests r
       SET id='PR-'||lpad((substring(r.id from 11)::bigint + 9)::text,3,'0'),
           payload=jsonb_set(r.payload,'{id}',
                    to_jsonb('PR-'||lpad((substring(r.id from 11)::bigint + 9)::text,3,'0')),true)
     WHERE left(r.id,10)='__PR_TMP__';
    SELECT count(*) INTO v_count FROM public.pr_requests;
    PERFORM setval('public.pr_request_number_seq',9+v_count,true);
    RETURN true;
END;
$function$;

DO $$
DECLARE v_count bigint;
BEGIN
    PERFORM pg_advisory_xact_lock(hashtext('public.pr_requests.numbering')::bigint);
    WITH numbered AS (
        SELECT id,row_number() OVER (ORDER BY substring(id from '[0-9]+$')::integer,id) rn
        FROM public.pr_requests
    )
    UPDATE public.pr_requests r
       SET id='__PR_TMP__'||lpad(numbered.rn::text,8,'0'),
           payload=jsonb_set(r.payload,'{id}',
                    to_jsonb('__PR_TMP__'||lpad(numbered.rn::text,8,'0')),true)
      FROM numbered WHERE r.id=numbered.id;
    UPDATE public.pr_requests r
       SET id='PR-'||lpad((substring(r.id from 11)::bigint + 9)::text,3,'0'),
           payload=jsonb_set(r.payload,'{id}',
                    to_jsonb('PR-'||lpad((substring(r.id from 11)::bigint + 9)::text,3,'0')),true)
     WHERE left(r.id,10)='__PR_TMP__';
    SELECT count(*) INTO v_count FROM public.pr_requests;
    PERFORM setval('public.pr_request_number_seq',9+v_count,true);
END;
$$;
