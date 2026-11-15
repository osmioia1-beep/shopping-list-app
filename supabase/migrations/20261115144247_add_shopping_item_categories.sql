ALTER TABLE public.items
  ADD COLUMN category text NOT NULL DEFAULT 'uncategorized',
  ADD CONSTRAINT items_category_check CHECK (
    category IN ('produce', 'bakery', 'meat-fish', 'chilled', 'pantry', 'frozen', 'drinks', 'household', 'other', 'uncategorized')
  );

ALTER TABLE public.purchase_history
  ADD COLUMN category text NOT NULL DEFAULT 'uncategorized',
  ADD CONSTRAINT purchase_history_category_check CHECK (
    category IN ('produce', 'bakery', 'meat-fish', 'chilled', 'pantry', 'frozen', 'drinks', 'household', 'other', 'uncategorized')
  );
