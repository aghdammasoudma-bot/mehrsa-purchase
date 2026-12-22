ALTER TABLE public.cmms_work_order_purchase_links
  DROP CONSTRAINT IF EXISTS cmms_work_order_purchase_links_purchase_request_id_fkey;
ALTER TABLE public.cmms_work_order_purchase_links
  ADD CONSTRAINT cmms_work_order_purchase_links_purchase_request_id_fkey
  FOREIGN KEY (purchase_request_id) REFERENCES public.pr_requests(id)
  ON UPDATE CASCADE ON DELETE RESTRICT;

CREATE OR REPLACE FUNCTION public.create_purchase_request(p_payload jsonb, p_submit boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_profile public.user_profiles%rowtype;
    v_id text;
    v_payload jsonb;
    v_status text;
BEGIN
    SELECT * INTO v_profile FROM public.user_profiles
    WHERE user_id = auth.uid() AND is_active = true;
    IF NOT FOUND OR v_profile.role NOT IN ('admin','tech','maintenance') THEN
        RAISE EXCEPTION 'اجازه ثبت درخواست ندارید.';
    END IF;
    IF COALESCE(TRIM(p_payload->>'title'),'') = '' THEN
        RAISE EXCEPTION 'عنوان درخواست الزامی است.';
    END IF;
    IF p_submit AND COALESCE(TRIM(p_payload->>'justification'),'') = '' THEN
        RAISE EXCEPTION 'توجیه فنی برای ارسال الزامی است.';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext('public.pr_requests.numbering')::bigint);
    v_id := 'PR-' || LPAD(nextval('public.pr_request_number_seq')::text, 3, '0');
    v_status := CASE WHEN NOT p_submit THEN 'draft'
                     WHEN v_profile.role = 'admin' THEN 'submitted'
                     ELSE 'admin_review' END;
    v_payload := (p_payload - 'id' - 'by' - 'role' - 'created_by')
        || jsonb_build_object('id',v_id,'by',v_profile.full_name,
                              'role',v_profile.role,'status',v_status);
    INSERT INTO public.pr_requests(id,payload,created_by,updated_at)
    VALUES (v_id,v_payload,auth.uid(),now());
    RETURN v_payload;
END;
$function$;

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
       SET id='PR-'||lpad((substring(r.id from 11)::bigint)::text,3,'0'),
           payload=jsonb_set(r.payload,'{id}',
                    to_jsonb('PR-'||lpad((substring(r.id from 11)::bigint)::text,3,'0')),true)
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
       SET id='PR-'||lpad((substring(r.id from 11)::bigint)::text,3,'0'),
           payload=jsonb_set(r.payload,'{id}',
                    to_jsonb('PR-'||lpad((substring(r.id from 11)::bigint)::text,3,'0')),true)
     WHERE left(r.id,10)='__PR_TMP__';
    SELECT count(*) INTO v_count FROM public.pr_requests;
    PERFORM setval('public.pr_request_number_seq',9+v_count,true);
END;
$$;
