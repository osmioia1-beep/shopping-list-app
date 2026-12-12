BEGIN;

-- Existing read policies scope these relations to the current list membership.
GRANT SELECT ON public.lists, public.items TO authenticated;
GRANT USAGE ON SCHEMA shopping_list_private TO authenticated;

CREATE POLICY shopping_list_own_memberships ON public.list_members
  FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
GRANT SELECT (list_id, user_id, role) ON public.list_members TO authenticated;
CREATE FUNCTION shopping_list_private.require_role(p_list integer, p_level text)
RETURNS void LANGUAGE plpgsql SET search_path = ''
AS $$
DECLARE
  actual_role text;
  canonical_owner uuid;
BEGIN
  IF p_level = 'owner' THEN
    SELECT owner_id INTO canonical_owner FROM public.lists WHERE id = p_list FOR UPDATE;
  ELSE
    SELECT owner_id INTO canonical_owner FROM public.lists WHERE id = p_list FOR SHARE;
  END IF;

  IF NOT FOUND OR auth.uid() IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Sem permissões para esta lista.';
  END IF;
  IF canonical_owner = auth.uid() THEN RETURN; END IF;

  SELECT role INTO actual_role FROM public.list_members
  WHERE list_id = p_list AND user_id = auth.uid() FOR SHARE;

  IF actual_role IS NULL OR (p_level = 'owner' AND actual_role <> 'owner')
     OR (p_level = 'editor' AND actual_role NOT IN ('owner', 'editor')) THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Sem permissões para esta lista.';
  END IF;
END;
$$;
CREATE FUNCTION shopping_list_private.provision()
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE actor uuid := auth.uid();
  actor_email text := auth.jwt()->>'email';
  new_list integer;
BEGIN
  IF actor IS NULL OR actor_email IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Sessão inválida.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.users WHERE id = actor) THEN
    UPDATE public.users SET email = actor_email, updated_at = now()
    WHERE id = actor AND email IS DISTINCT FROM actor_email;
    RETURN;
  END IF;
  INSERT INTO public.users (id, email) VALUES (actor, actor_email)
  ON CONFLICT (id) DO NOTHING;
  IF NOT FOUND THEN RETURN; END IF;
  INSERT INTO public.lists (name, owner_id)
  VALUES ('A minha primeira lista', actor) RETURNING id INTO new_list;
  INSERT INTO public.list_members (list_id, user_id, role) VALUES (new_list, actor, 'owner');
  INSERT INTO public.items (list_id, name, quantity) VALUES (new_list, 'Leite 🥛', 1);
END;
$$;
CREATE FUNCTION public.shopping_list_provision()
RETURNS void LANGUAGE sql SET search_path = ''
AS $$
  SELECT shopping_list_private.provision();
$$;
CREATE FUNCTION public.shopping_list_lists()
RETURNS jsonb LANGUAGE sql STABLE SET search_path = ''
AS $$
  SELECT coalesce(jsonb_agg(to_jsonb(result) ORDER BY result.created_at DESC), '[]'::jsonb)
  FROM (
    SELECT l.*, l.id AS list_id,
           CASE WHEN l.owner_id = auth.uid() THEN 'owner' ELSE m.role END AS role,
           count(i.id) AS total_items,
           count(i.id) FILTER (WHERE i.purchased) AS purchased_items
    FROM public.lists l
    LEFT JOIN public.list_members m ON m.list_id = l.id AND m.user_id = auth.uid()
    LEFT JOIN public.items i ON i.list_id = l.id
    WHERE l.owner_id = auth.uid() OR m.role IN ('owner', 'editor', 'viewer')
    GROUP BY l.id, m.role
  ) result;
$$;
CREATE FUNCTION shopping_list_private.create_list(p_name text)
RETURNS public.lists LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE result public.lists;
BEGIN
  IF nullif(btrim(p_name), '') IS NULL THEN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Introduz o nome da lista.'; END IF;
  PERFORM shopping_list_private.provision();
  PERFORM 1 FROM public.users WHERE id = auth.uid() FOR UPDATE;
  IF EXISTS (SELECT 1 FROM public.lists WHERE owner_id = auth.uid() AND lower(name) = lower(btrim(p_name))) THEN
    RAISE EXCEPTION USING ERRCODE = 'PT409', MESSAGE = 'Já existe uma lista com este nome';
  END IF;
  INSERT INTO public.lists (name, owner_id) VALUES (btrim(p_name), auth.uid()) RETURNING * INTO result;
  INSERT INTO public.list_members (list_id, user_id, role) VALUES (result.id, auth.uid(), 'owner');
  RETURN result;
END;
$$;
CREATE FUNCTION public.shopping_list_create_list(p_name text)
RETURNS jsonb LANGUAGE sql SET search_path = ''
AS $$
  SELECT to_jsonb(shopping_list_private.create_list(p_name));
$$;
CREATE FUNCTION shopping_list_private.rename_list(p_list integer, p_name text)
RETURNS public.lists LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE result public.lists;
BEGIN
  PERFORM shopping_list_private.require_role(p_list, 'owner');
  IF nullif(btrim(p_name), '') IS NULL THEN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Introduz o nome da lista.'; END IF;
  UPDATE public.lists SET name = btrim(p_name), updated_at = now() WHERE id = p_list RETURNING * INTO result;
  RETURN result;
END;
$$;
CREATE FUNCTION public.shopping_list_rename_list(p_list integer, p_name text)
RETURNS jsonb LANGUAGE sql SET search_path = ''
AS $$
  SELECT to_jsonb(shopping_list_private.rename_list(p_list, p_name));
$$;
CREATE FUNCTION shopping_list_private.delete_list(p_list integer)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  PERFORM shopping_list_private.require_role(p_list, 'owner');
  DELETE FROM public.lists WHERE id = p_list;
END;
$$;
CREATE FUNCTION public.shopping_list_delete_list(p_list integer)
RETURNS void LANGUAGE sql SET search_path = ''
AS $$
  SELECT shopping_list_private.delete_list(p_list);
$$;
CREATE FUNCTION shopping_list_private.members(p_list integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  PERFORM shopping_list_private.require_role(p_list, 'viewer');
  RETURN (SELECT coalesce(jsonb_agg(to_jsonb(member) ORDER BY member.joined_at), '[]'::jsonb)
    FROM (SELECT u.id, u.email, u.name, u.avatar_url,
                 CASE WHEN u.id = l.owner_id THEN 'owner' ELSE m.role END AS role, m.joined_at
          FROM public.list_members m JOIN public.users u ON u.id = m.user_id
          JOIN public.lists l ON l.id = m.list_id WHERE m.list_id = p_list) member);
END;
$$;
CREATE FUNCTION public.shopping_list_members(p_list integer)
RETURNS jsonb LANGUAGE sql SET search_path = ''
AS $$
  SELECT shopping_list_private.members(p_list);
$$;
CREATE FUNCTION shopping_list_private.invite_email(p_list integer, p_email text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE recipient uuid;
BEGIN
  PERFORM shopping_list_private.require_role(p_list, 'owner');
  SELECT id INTO recipient FROM public.users WHERE email = btrim(p_email);
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = 'PT404', MESSAGE = 'Não foi encontrado um utilizador com este e-mail.'; END IF;
  IF EXISTS (SELECT 1 FROM public.lists WHERE id = p_list AND owner_id = recipient) THEN RETURN; END IF;
  INSERT INTO public.list_members (list_id, user_id, role) VALUES (p_list, recipient, 'editor')
  ON CONFLICT (list_id, user_id) DO UPDATE SET role = 'editor'
    WHERE public.list_members.role <> 'owner';
END;
$$;
CREATE FUNCTION public.shopping_list_invite_email(p_list integer, p_email text)
RETURNS void LANGUAGE sql SET search_path = ''
AS $$
  SELECT shopping_list_private.invite_email(p_list, p_email);
$$;
CREATE FUNCTION shopping_list_private.create_invite(p_list integer, p_role text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE result text;
BEGIN
  PERFORM shopping_list_private.require_role(p_list, 'owner');
  IF p_role IS NULL OR p_role NOT IN ('viewer', 'editor') THEN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Papel inválido.'; END IF;
  INSERT INTO public.list_invites (token, list_id, invited_by, role)
  VALUES (gen_random_uuid()::text, p_list, auth.uid(), p_role) RETURNING token INTO result;
  RETURN result;
END;
$$;
CREATE FUNCTION public.shopping_list_create_invite(p_list integer, p_role text)
RETURNS text LANGUAGE sql SET search_path = ''
AS $$
  SELECT shopping_list_private.create_invite(p_list, p_role);
$$;
CREATE FUNCTION shopping_list_private.accept_invite(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE actor uuid := auth.uid();
  actor_email text := auth.jwt()->>'email';
  list_name text;
  invitation public.list_invites;
BEGIN
  IF actor IS NULL OR actor_email IS NULL THEN
    RAISE EXCEPTION USING ERRCODE = '42501', MESSAGE = 'Sessão inválida.';
  END IF;
  -- Acquire the parent before the invite so list deletion uses the same lock order.
  SELECT l.name INTO list_name FROM public.lists l
  JOIN public.list_invites i ON i.list_id = l.id WHERE i.token = p_token FOR SHARE OF l;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = 'PT404', MESSAGE = 'Convite não encontrado'; END IF;
  SELECT * INTO invitation FROM public.list_invites WHERE token = p_token FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = 'PT404', MESSAGE = 'Convite não encontrado'; END IF;
  IF invitation.expires_at IS NULL OR invitation.expires_at <= now() THEN
    RAISE EXCEPTION USING ERRCODE = 'PT410', MESSAGE = 'Este convite expirou';
  END IF;
  IF invitation.used_at IS NOT NULL THEN
    RAISE EXCEPTION USING ERRCODE = 'PT409', MESSAGE = 'Este convite já foi utilizado';
  END IF;
  IF invitation.role NOT IN ('editor', 'viewer') THEN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Papel inválido.'; END IF;
  INSERT INTO public.users (id, email) VALUES (actor, actor_email) ON CONFLICT (id) DO NOTHING;
  INSERT INTO public.list_members (list_id, user_id, role)
  VALUES (invitation.list_id, actor, invitation.role) ON CONFLICT (list_id, user_id) DO NOTHING;
  IF NOT FOUND THEN
    RAISE EXCEPTION USING ERRCODE = 'PT409', MESSAGE = 'Já és membro desta lista';
  END IF;
  UPDATE public.list_invites SET used_at = now(), used_by = actor WHERE id = invitation.id;
  RETURN jsonb_build_object('listId', invitation.list_id, 'role', invitation.role,
    'message', format('Foste adicionado à lista "%s" como %s', list_name, invitation.role));
END;
$$;
CREATE FUNCTION public.shopping_list_accept_invite(p_token text)
RETURNS jsonb LANGUAGE sql SET search_path = ''
AS $$
  SELECT shopping_list_private.accept_invite(p_token);
$$;
CREATE FUNCTION shopping_list_private.change_member(p_list integer, p_user uuid, p_role text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  PERFORM shopping_list_private.require_role(p_list, 'owner');
  IF p_role IS NULL OR p_role NOT IN ('owner', 'viewer', 'editor') THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Papel inválido.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.lists WHERE id = p_list AND owner_id = p_user AND p_role <> 'owner') THEN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'O proprietário mantém o seu papel.'; END IF;
  UPDATE public.list_members SET role = p_role WHERE list_id = p_list AND user_id = p_user;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = 'PT404', MESSAGE = 'Membro não encontrado.'; END IF;
END;
$$;
CREATE FUNCTION public.shopping_list_change_member(p_list integer, p_user uuid, p_role text)
RETURNS void LANGUAGE sql SET search_path = ''
AS $$
  SELECT shopping_list_private.change_member(p_list, p_user, p_role);
$$;
CREATE FUNCTION shopping_list_private.remove_member(p_list integer, p_user uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  PERFORM shopping_list_private.require_role(p_list, 'owner');
  IF EXISTS (SELECT 1 FROM public.lists WHERE id = p_list AND owner_id = p_user) THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Não podes remover o proprietário.';
  END IF;
  DELETE FROM public.list_members WHERE list_id = p_list AND user_id = p_user;
END;
$$;
CREATE FUNCTION public.shopping_list_remove_member(p_list integer, p_user uuid)
RETURNS void LANGUAGE sql SET search_path = ''
AS $$
  SELECT shopping_list_private.remove_member(p_list, p_user);
$$;
CREATE FUNCTION shopping_list_private.add_item(p_list integer, p_name text, p_quantity integer, p_unit text, p_category text)
RETURNS public.items LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE result public.items;
BEGIN
  PERFORM shopping_list_private.require_role(p_list, 'editor');
  IF nullif(btrim(p_name), '') IS NULL THEN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Introduz o nome do produto.'; END IF;
  IF p_quantity < 1 THEN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Introduz uma quantidade inteira positiva.'; END IF;
  INSERT INTO public.items (list_id, name, quantity, unit, category, created_by)
  VALUES (p_list, btrim(p_name), coalesce(p_quantity, 1), coalesce(p_unit, 'un'),
          coalesce(p_category, 'uncategorized'), auth.uid()) RETURNING * INTO result;
  RETURN result;
END;
$$;
CREATE FUNCTION public.shopping_list_add_item(p_list integer, p_name text, p_quantity integer, p_unit text, p_category text)
RETURNS jsonb LANGUAGE sql SET search_path = ''
AS $$
  SELECT to_jsonb(shopping_list_private.add_item(p_list, p_name, p_quantity, p_unit, p_category));
$$;
CREATE FUNCTION shopping_list_private.edit_item(p_list integer, p_item integer, p_name text, p_quantity integer, p_unit text, p_category text)
RETURNS public.items LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE result public.items;
BEGIN
  PERFORM shopping_list_private.require_role(p_list, 'editor');
  IF p_quantity < 1 THEN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Introduz uma quantidade inteira positiva.'; END IF;
  UPDATE public.items SET name = coalesce(nullif(btrim(p_name), ''), name),
    quantity = coalesce(p_quantity, quantity), unit = coalesce(p_unit, unit),
    category = coalesce(p_category, category), updated_at = now()
  WHERE list_id = p_list AND id = p_item RETURNING * INTO result;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = 'PT404', MESSAGE = 'Produto não encontrado.'; END IF;
  RETURN result;
END;
$$;
CREATE FUNCTION public.shopping_list_edit_item(p_list integer, p_item integer, p_name text, p_quantity integer, p_unit text, p_category text)
RETURNS jsonb LANGUAGE sql SET search_path = ''
AS $$
  SELECT to_jsonb(shopping_list_private.edit_item(p_list, p_item, p_name, p_quantity, p_unit, p_category));
$$;
CREATE FUNCTION shopping_list_private.set_purchased(p_list integer, p_item integer, p_purchased boolean)
RETURNS public.items LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE result public.items;
BEGIN
  PERFORM shopping_list_private.require_role(p_list, 'editor');
  IF p_purchased IS NULL THEN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Estado de compra inválido.'; END IF;
  SELECT * INTO result FROM public.items WHERE list_id = p_list AND id = p_item FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION USING ERRCODE = 'PT404', MESSAGE = 'Produto não encontrado.'; END IF;
  IF result.purchased IS NOT DISTINCT FROM p_purchased THEN RETURN result; END IF;
  UPDATE public.items SET purchased = p_purchased, updated_at = now()
    WHERE list_id = p_list AND id = p_item RETURNING * INTO result;
  IF p_purchased THEN
    INSERT INTO public.purchase_history (list_id, name, quantity, unit, category)
    VALUES (p_list, result.name, result.quantity, result.unit, result.category);
  END IF;
  RETURN result;
END;
$$;
CREATE FUNCTION public.shopping_list_set_purchased(p_list integer, p_item integer, p_purchased boolean)
RETURNS jsonb LANGUAGE sql SET search_path = ''
AS $$
  SELECT to_jsonb(shopping_list_private.set_purchased(p_list, p_item, p_purchased));
$$;
CREATE FUNCTION shopping_list_private.delete_item(p_list integer, p_item integer)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  PERFORM shopping_list_private.require_role(p_list, 'editor');
  DELETE FROM public.items WHERE list_id = p_list AND id = p_item;
END;
$$;
CREATE FUNCTION public.shopping_list_delete_item(p_list integer, p_item integer)
RETURNS void LANGUAGE sql SET search_path = ''
AS $$
  SELECT shopping_list_private.delete_item(p_list, p_item);
$$;
CREATE FUNCTION shopping_list_private.add_history(p_list integer, p_name text, p_quantity integer, p_unit text, p_category text)
RETURNS public.purchase_history LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE result public.purchase_history;
BEGIN
  PERFORM shopping_list_private.require_role(p_list, 'editor');
  IF nullif(btrim(p_name), '') IS NULL THEN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Introduz o nome do produto.'; END IF;
  IF p_quantity < 1 THEN RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Introduz uma quantidade inteira positiva.'; END IF;
  INSERT INTO public.purchase_history (list_id, name, quantity, unit, category)
  VALUES (p_list, btrim(p_name), coalesce(p_quantity, 1), coalesce(p_unit, 'un'),
          coalesce(p_category, 'uncategorized')) RETURNING * INTO result;
  RETURN result;
END;
$$;
CREATE FUNCTION public.shopping_list_add_history(p_list integer, p_name text, p_quantity integer, p_unit text, p_category text)
RETURNS jsonb LANGUAGE sql SET search_path = ''
AS $$
  SELECT to_jsonb(shopping_list_private.add_history(p_list, p_name, p_quantity, p_unit, p_category));
$$;
CREATE FUNCTION public.shopping_list_items(p_list integer)
RETURNS SETOF public.items LANGUAGE sql STABLE SET search_path = ''
AS $$
  SELECT * FROM public.items WHERE list_id = p_list ORDER BY purchased, lower(name), id;
$$;
CREATE FUNCTION shopping_list_private.history(p_list integer)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT coalesce(jsonb_agg(to_jsonb(history) ORDER BY last_purchased_at DESC), '[]'::jsonb)
  FROM (
    SELECT name, unit, (array_agg(category ORDER BY purchased_at DESC, id DESC))[1] AS category,
           count(*) AS times_purchased, max(purchased_at) AS last_purchased_at,
           sum(quantity) AS total_quantity
    FROM public.purchase_history
    WHERE list_id = p_list AND shopping_list_private.can_read_list(p_list)
    GROUP BY name, unit
  ) history;
$$;
CREATE FUNCTION shopping_list_private.stats(p_list integer)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = ''
AS $$
  SELECT to_jsonb(products) || to_jsonb(history)
  FROM (
    SELECT count(*) FILTER (WHERE NOT purchased) AS active_count,
           count(*) FILTER (WHERE purchased) AS purchased_count,
           count(*) AS total_count,
           coalesce(sum(quantity) FILTER (WHERE NOT purchased), 0) AS active_quantity,
           coalesce(sum(quantity) FILTER (WHERE purchased), 0) AS purchased_quantity
    FROM public.items WHERE list_id = p_list AND shopping_list_private.can_read_list(p_list)
  ) products CROSS JOIN (
    SELECT count(DISTINCT name) AS unique_items_purchased, count(*) AS total_purchases
    FROM public.purchase_history WHERE list_id = p_list AND shopping_list_private.can_read_list(p_list)
  ) history;
$$;

CREATE FUNCTION public.shopping_list_history(p_list integer)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = ''
AS $$ SELECT shopping_list_private.history(p_list) $$;

CREATE FUNCTION public.shopping_list_stats(p_list integer)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = ''
AS $$ SELECT shopping_list_private.stats(p_list) $$;

REVOKE ALL ON FUNCTION shopping_list_private.history(integer), shopping_list_private.stats(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.history(integer), shopping_list_private.stats(integer) TO authenticated;

REVOKE ALL ON FUNCTION shopping_list_private.require_role(integer, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.provision() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.provision() TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_provision() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_provision() TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_lists() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_lists() TO authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.create_list(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.create_list(text) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_create_list(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_create_list(text) TO authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.rename_list(integer, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.rename_list(integer, text) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_rename_list(integer, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_rename_list(integer, text) TO authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.delete_list(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.delete_list(integer) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_delete_list(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_delete_list(integer) TO authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.members(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.members(integer) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_members(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_members(integer) TO authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.invite_email(integer, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.invite_email(integer, text) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_invite_email(integer, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_invite_email(integer, text) TO authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.create_invite(integer, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.create_invite(integer, text) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_create_invite(integer, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_create_invite(integer, text) TO authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.accept_invite(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.accept_invite(text) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_accept_invite(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_accept_invite(text) TO authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.change_member(integer, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.change_member(integer, uuid, text) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_change_member(integer, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_change_member(integer, uuid, text) TO authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.remove_member(integer, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.remove_member(integer, uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_remove_member(integer, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_remove_member(integer, uuid) TO authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.add_item(integer, text, integer, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.add_item(integer, text, integer, text, text) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_add_item(integer, text, integer, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_add_item(integer, text, integer, text, text) TO authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.edit_item(integer, integer, text, integer, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.edit_item(integer, integer, text, integer, text, text) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_edit_item(integer, integer, text, integer, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_edit_item(integer, integer, text, integer, text, text) TO authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.set_purchased(integer, integer, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.set_purchased(integer, integer, boolean) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_set_purchased(integer, integer, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_set_purchased(integer, integer, boolean) TO authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.delete_item(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.delete_item(integer, integer) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_delete_item(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_delete_item(integer, integer) TO authenticated;
REVOKE ALL ON FUNCTION shopping_list_private.add_history(integer, text, integer, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION shopping_list_private.add_history(integer, text, integer, text, text) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_add_history(integer, text, integer, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_add_history(integer, text, integer, text, text) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_items(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_items(integer) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_history(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_history(integer) TO authenticated;
REVOKE ALL ON FUNCTION public.shopping_list_stats(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.shopping_list_stats(integer) TO authenticated;

COMMIT;
