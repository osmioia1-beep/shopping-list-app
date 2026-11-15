ALTER TABLE public.items
  ADD COLUMN unit text NOT NULL DEFAULT 'un',
  ADD CONSTRAINT items_unit_check CHECK (unit IN ('un', 'g', 'kg', 'ml', 'L', 'emb'));

ALTER TABLE public.purchase_history
  ADD COLUMN unit text NOT NULL DEFAULT 'un',
  ADD CONSTRAINT purchase_history_unit_check CHECK (unit IN ('un', 'g', 'kg', 'ml', 'L', 'emb'));
