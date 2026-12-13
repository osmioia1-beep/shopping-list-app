import { supabase } from "./supabase.js";

async function rpc(name, parameters) {
  const { data, error, status } = await supabase.rpc(`shopping_list_${name}`, parameters);
  if (error) {
    throw Object.assign(new Error(error.message), { status });
  }
  return data;
}

const list = id => ({ p_list: id });
const item = (listId, itemId) => ({ ...list(listId), p_item: itemId });
const product = ({ name, quantity, unit, category }) => ({
  p_name: name ?? null,
  p_quantity: quantity ?? null,
  p_unit: unit ?? null,
  p_category: category ?? null,
});

export const provisionUser = () => rpc("provision");
export const getLists = () => rpc("lists");
export const createList = name => rpc("create_list", { p_name: name });
export const updateList = (id, name) => rpc("rename_list", { ...list(id), p_name: name });
export const deleteList = id => rpc("delete_list", list(id));

export const getItems = id => rpc("items", list(id));
export const addItem = (id, name, quantity, unit, category) =>
  rpc("add_item", { ...list(id), ...product({ name, quantity, unit, category }) });
export const updateItem = (listId, itemId, data) =>
  rpc("edit_item", { ...item(listId, itemId), ...product(data) });
export const toggleItem = (listId, itemId, purchased) =>
  rpc("set_purchased", { ...item(listId, itemId), p_purchased: purchased });
export const deleteItem = (listId, itemId) => rpc("delete_item", item(listId, itemId));

export const getHistory = id => rpc("history", list(id));
export const addToHistory = (id, name, quantity) =>
  rpc("add_history", { ...list(id), ...product({ name, quantity }) });
export const getStats = id => rpc("stats", list(id));

export async function createInvite(id, role) {
  const token = await rpc("create_invite", { ...list(id), p_role: role });
  return { inviteLink: `/#accept-invite/${encodeURIComponent(token)}` };
}
export const acceptInvite = token => rpc("accept_invite", { p_token: token });
