BEGIN;

DO $$
DECLARE
  owner_id uuid := gen_random_uuid();
  viewer_id uuid := gen_random_uuid();
  editor_id uuid := gen_random_uuid();
  outsider_id uuid := gen_random_uuid();
  target_list integer;
  other_list integer;
  target_item integer;
  token text;
BEGIN
  INSERT INTO public.users (id, email) VALUES
    (viewer_id, 'viewer@example.test'),
    (editor_id, 'editor@example.test'),
    (outsider_id, 'outsider@example.test');

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', owner_id, 'email', 'owner@example.test')::text, true);
  SET LOCAL ROLE authenticated;

  PERFORM public.shopping_list_provision();
  PERFORM public.shopping_list_provision();
  IF jsonb_array_length(public.shopping_list_lists()) <> 1 THEN
    RAISE EXCEPTION 'Registration did not provision exactly one list';
  END IF;
  other_list := (public.shopping_list_lists()->0->>'id')::integer;
  target_list := (public.shopping_list_create_list(' Ensaio ')->>'id')::integer;
  IF public.shopping_list_rename_list(target_list, ' Compras ')->>'name' <> 'Compras' THEN
    RAISE EXCEPTION 'Rename failed';
  END IF;
  BEGIN
    PERFORM public.shopping_list_create_list('compras');
    RAISE EXCEPTION 'Duplicate list allowed';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;

  target_item := (public.shopping_list_add_item(target_list, ' Leite ', 3, 'L', 'chilled')->>'id')::integer;
  PERFORM public.shopping_list_invite_email(target_list, 'editor@example.test');
  token := public.shopping_list_create_invite(target_list, 'viewer');

  IF jsonb_array_length(public.shopping_list_members(target_list)) <> 2 THEN
    RAISE EXCEPTION 'Expected owner and editor';
  END IF;
  BEGIN
    PERFORM public.shopping_list_change_member(target_list, owner_id, 'viewer');
    RAISE EXCEPTION 'Canonical owner could be demoted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  BEGIN
    PERFORM count(*) FROM public.users;
    RAISE EXCEPTION 'Direct user table read allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    UPDATE public.items SET quantity = 50 WHERE id = target_item;
    RAISE EXCEPTION 'Direct item update allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', viewer_id, 'email', 'viewer@example.test')::text, true);
  IF (public.shopping_list_accept_invite(token)->>'listId')::integer <> target_list THEN
    RAISE EXCEPTION 'Viewer failed to accept invite';
  END IF;
  IF (SELECT count(*) FROM public.shopping_list_items(target_list)) <> 1 THEN
    RAISE EXCEPTION 'Viewer cannot see shared products';
  END IF;
  IF EXISTS (SELECT 1 FROM public.shopping_list_items(other_list)) THEN
    RAISE EXCEPTION 'Viewer saw a private list';
  END IF;
  BEGIN
    PERFORM public.shopping_list_set_purchased(target_list, target_item, true);
    RAISE EXCEPTION 'Viewer can write products';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', outsider_id, 'email', 'outsider@example.test')::text, true);
  BEGIN
    PERFORM public.shopping_list_accept_invite(token);
    RAISE EXCEPTION 'Used invite could be reused';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
  END;
  IF jsonb_array_length(public.shopping_list_lists()) <> 0 OR
     EXISTS (SELECT 1 FROM public.shopping_list_items(target_list)) OR
     jsonb_array_length(public.shopping_list_history(target_list)) <> 0 OR
     (public.shopping_list_stats(target_list)->>'total_count')::integer <> 0 THEN
    RAISE EXCEPTION 'Outsider saw private list data';
  END IF;
  BEGIN
    PERFORM public.shopping_list_members(target_list);
    RAISE EXCEPTION 'Outsider saw member profiles';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', editor_id, 'email', 'editor@example.test')::text, true);
  PERFORM public.shopping_list_edit_item(target_list, target_item, NULL, 4, NULL, NULL);
  PERFORM public.shopping_list_set_purchased(target_list, target_item, true);
  PERFORM public.shopping_list_set_purchased(target_list, target_item, true);
  IF (public.shopping_list_history(target_list)->0->>'total_quantity')::integer <> 4 OR
     (public.shopping_list_stats(target_list)->>'total_purchases')::integer <> 1 OR
     public.shopping_list_history(target_list)->0->>'unit' <> 'L' OR
     public.shopping_list_history(target_list)->0->>'category' <> 'chilled' THEN
    RAISE EXCEPTION 'Purchase/history did not preserve data or deduplicate';
  END IF;
  PERFORM public.shopping_list_set_purchased(target_list, target_item, false);
  PERFORM public.shopping_list_add_history(target_list, 'Maçã', 2, 'un', 'produce');
  IF (public.shopping_list_stats(target_list)->>'total_purchases')::integer <> 2 THEN
    RAISE EXCEPTION 'Manual history entry missing';
  END IF;
  BEGIN
    PERFORM public.shopping_list_delete_list(target_list);
    RAISE EXCEPTION 'Editor could delete the list';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.shopping_list_edit_item(target_list, -1, 'Invalid', 2, NULL, NULL);
    RAISE EXCEPTION 'Missing item accepted';
  EXCEPTION WHEN SQLSTATE 'PT404' THEN NULL;
  END;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', owner_id, 'email', 'owner@example.test')::text, true);
  PERFORM public.shopping_list_change_member(target_list, editor_id, 'owner');
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', editor_id, 'email', 'editor@example.test')::text, true);
  PERFORM public.shopping_list_rename_list(target_list, ' Compras em família ');
  BEGIN
    PERFORM public.shopping_list_remove_member(target_list, owner_id);
    RAISE EXCEPTION 'Delegated owner removed the canonical owner';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', owner_id, 'email', 'owner@example.test')::text, true);
  PERFORM public.shopping_list_change_member(target_list, editor_id, 'viewer');
  PERFORM public.shopping_list_remove_member(target_list, viewer_id);
  PERFORM public.shopping_list_delete_item(target_list, target_item);

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', editor_id, 'email', 'editor@example.test')::text, true);
  BEGIN
    PERFORM public.shopping_list_add_item(target_list, 'Forbidden', 1, 'un', 'other');
    RAISE EXCEPTION 'Former editor retained write access';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', viewer_id, 'email', 'viewer@example.test')::text, true);
  IF EXISTS (SELECT 1 FROM public.lists WHERE id = target_list) THEN
    RAISE EXCEPTION 'Former viewer retained read access';
  END IF;

  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', owner_id, 'email', 'owner@example.test')::text, true);
  PERFORM public.shopping_list_delete_list(target_list);
  IF EXISTS (SELECT 1 FROM public.lists WHERE id = target_list) THEN
    RAISE EXCEPTION 'List delete failed';
  END IF;

  SET LOCAL ROLE anon;
  PERFORM set_config('request.jwt.claims', '{}', true);
  BEGIN
    PERFORM public.shopping_list_lists();
    RAISE EXCEPTION 'Anonymous RPC execution allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END;
$$;

ROLLBACK;
