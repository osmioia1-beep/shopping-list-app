import { Router } from "express";
import { pool } from "../db/database.js";
import { authorizeListAccess, requireListWriteAccess } from "../middleware/auth.js";
import { ITEM_UNITS } from "../item-units.js";
import { ITEM_CATEGORIES } from "../item-categories.js";

const router = Router({ mergeParams: true });

router.use(authorizeListAccess());

// Get all items for a list
router.get("/", async (req, res) => {
  const { listId } = req.params;
  try {
    // Get items: unpurchased first (alphabetical), then purchased (alphabetical)
    const items = await pool.query(
      `SELECT * FROM items
       WHERE list_id = $1
       ORDER BY purchased ASC, LOWER(name) ASC`,
      [listId]
    );
    res.json(items.rows);
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: "Internal server error" });
  }
});

// Add item to a list
router.post("/", requireListWriteAccess, async (req, res) => {
  const { listId } = req.params;
  const { name, quantity, unit = "un", category = "uncategorized" } = req.body;

  if (!name || !name.trim()) {
    return res.status(400).json({ error: "Name is required" });
  }
  if (!ITEM_UNITS.includes(unit)) {
    return res.status(400).json({ error: "Unidade inválida." });
  }
  if (!ITEM_CATEGORIES.includes(category)) {
    return res.status(400).json({ error: "Categoria inválida." });
  }

  try {
    const qty = Math.max(1, parseInt(quantity) || 1);
    const result = await pool.query(
      "INSERT INTO items (list_id, name, quantity, unit, category) VALUES ($1, $2, $3, $4, $5) RETURNING *",
      [listId, name.trim(), qty, unit, category]
    );
    res.status(201).json(result.rows[0]);
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: "Internal server error" });
  }
});

// Edit item (name and/or quantity)
router.put("/:itemId", requireListWriteAccess, async (req, res) => {
  const { listId, itemId } = req.params;
  const { name, quantity, unit, category } = req.body;
  const qty = quantity === undefined ? null : Number(quantity);
  if (qty !== null && (!Number.isInteger(qty) || qty < 1 || qty > 2147483647)) {
    return res.status(400).json({ error: "Introduz uma quantidade inteira entre 1 e 2147483647." });
  }
  if (unit !== undefined && !ITEM_UNITS.includes(unit)) {
    return res.status(400).json({ error: "Unidade inválida." });
  }
  if (category !== undefined && !ITEM_CATEGORIES.includes(category)) {
    return res.status(400).json({ error: "Categoria inválida." });
  }

  try {
    const updated = await pool.query(
      `UPDATE items SET name = COALESCE($1, name), quantity = COALESCE($2, quantity),
         unit = COALESCE($3, unit), category = COALESCE($4, category), updated_at = NOW()
       WHERE id = $5 AND list_id = $6 RETURNING *`,
      [name?.trim() || null, qty, unit ?? null, category ?? null, itemId, listId]
    );
    if (updated.rows.length === 0) {
      return res.status(404).json({ error: "Item not found" });
    }
    res.json(updated.rows[0]);
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: "Internal server error" });
  }
});

// Toggle purchased status (and move to end)
router.patch("/:itemId/toggle", requireListWriteAccess, async (req, res) => {
  const { listId, itemId } = req.params;

  try {
    const item = await pool.query(
      "SELECT * FROM items WHERE id = $1 AND list_id = $2",
      [itemId, listId]
    );
    if (item.rows.length === 0) {
      return res.status(404).json({ error: "Item not found" });
    }

    const newStatus = !item.rows[0].purchased;
    const updated = await pool.query(
      "UPDATE items SET purchased = $1, updated_at = NOW() WHERE id = $2 RETURNING *",
      [newStatus, itemId]
    );

    // Record in history when marking as purchased
    if (newStatus === true) {
      await pool.query(
        "INSERT INTO purchase_history (list_id, name, quantity, unit, category) VALUES ($1, $2, $3, $4, $5)",
        [listId, updated.rows[0].name, updated.rows[0].quantity, updated.rows[0].unit ?? "un", updated.rows[0].category ?? "uncategorized"]
      );
    }

    res.json(updated.rows[0]);
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: "Internal server error" });
  }
});

// Delete item
router.delete("/:itemId", requireListWriteAccess, async (req, res) => {
  const { listId, itemId } = req.params;

  try {
    await pool.query("DELETE FROM items WHERE id = $1 AND list_id = $2", [itemId, listId]);
    res.json({ success: true, id: parseInt(itemId) });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: "Internal server error" });
  }
});

export default router;
