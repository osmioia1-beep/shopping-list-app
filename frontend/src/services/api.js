import * as expressApi from "./api-express.js";
import * as supabaseApi from "./api-supabase.js";

const api = import.meta.env.VITE_DATA_API === "supabase" ? supabaseApi : expressApi;

export const {
  provisionUser, getLists, createList, updateList, deleteList,
  getItems, addItem, updateItem, toggleItem, deleteItem,
  getHistory, addToHistory, getStats, createInvite, acceptInvite,
} = api;
