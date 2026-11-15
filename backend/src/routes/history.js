import { Router } from "express";
import { pool } from "../db/database.js";
import { authorizeListAccess, requireListWriteAccess } from "../middleware/auth.js";
import { ITEM_UNITS } from "../item-units.js";

const router = Router({ mergeParams: true });

router.use(authorizeListAccess());

// Get purchase history for a list
router.get("/history", async (req, res) => {
  const { listId } = req.params;
  try {
    const history = await pool.query(
      `SELECT 
        name, unit,
        COUNT(*) as times_purchased,
        MAX(purchased_at) as last_purchased_at,
        SUM(quantity) as total_quantity
       FROM purchase_history
       WHERE list_id = $1
       GROUP BY name, unit
       ORDER BY last_purchased_at DESC`,
      [listId]
    );
    res.json(history.rows);
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: "Internal server error" });
  }
});

// Record a purchase in history (called when item is toggled to purchased)
router.post("/history", requireListWriteAccess, async (req, res) => {
  const { listId } = req.params;
  const { name, quantity, unit = "un" } = req.body;

  if (!name || !name.trim()) {
    return res.status(400).json({ error: "Name is required" });
  }
  if (!ITEM_UNITS.includes(unit)) {
    return res.status(400).json({ error: "Unidade inválida." });
  }

  try {
    const result = await pool.query(
      "INSERT INTO purchase_history (list_id, name, quantity, unit) VALUES ($1, $2, $3, $4) RETURNING *",
      [listId, name.trim(), Math.max(1, parseInt(quantity) || 1), unit]
    );
    res.status(201).json(result.rows[0]);
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: "Internal server error" });
  }
});

// Get list statistics
router.get("/stats", async (req, res) => {
  const { listId } = req.params;
  try {
    const stats = await pool.query(
      `SELECT 
        COUNT(*) FILTER (WHERE purchased = false) as active_count,
        COUNT(*) FILTER (WHERE purchased = true) as purchased_count,
        COUNT(*) as total_count,
        COALESCE(SUM(quantity) FILTER (WHERE purchased = false), 0) as active_quantity,
        COALESCE(SUM(quantity) FILTER (WHERE purchased = true), 0) as purchased_quantity
       FROM items
       WHERE list_id = $1`,
      [listId]
    );

    const historyStats = await pool.query(
      `SELECT 
        COUNT(DISTINCT name) as unique_items_purchased,
        COUNT(*) as total_purchases
       FROM purchase_history
       WHERE list_id = $1`,
      [listId]
    );

    res.json({
      ...stats.rows[0],
      ...historyStats.rows[0],
    });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: "Internal server error" });
  }
});

export default router;
