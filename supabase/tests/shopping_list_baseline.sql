-- Bootstrap for a disposable Supabase database before running migrations.
-- Represents the six legacy tables before the checked-in migrations.
-- Run only against an empty sandbox.
CREATE TABLE public.users (
  id uuid DEFAULT gen_random_uuid() NOT NULL,
  email text NOT NULL,
  name text,
  avatar_url text,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  PRIMARY KEY (id),
  UNIQUE (email)
);

CREATE TABLE public.lists (
  id serial NOT NULL,
  name text NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  owner_id uuid,
  PRIMARY KEY (id),
  FOREIGN KEY (owner_id) REFERENCES public.users(id) ON DELETE CASCADE
);

CREATE TABLE public.items (
  id serial NOT NULL,
  list_id integer NOT NULL,
  name text NOT NULL,
  quantity integer DEFAULT 1 NOT NULL,
  purchased boolean DEFAULT false NOT NULL,
  sort_order integer DEFAULT 0 NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  updated_at timestamp with time zone DEFAULT now(),
  created_by uuid,
  PRIMARY KEY (id),
  FOREIGN KEY (list_id) REFERENCES public.lists(id) ON DELETE CASCADE,
  FOREIGN KEY (created_by) REFERENCES public.users(id) ON DELETE SET NULL
);

CREATE TABLE public.list_members (
  id serial NOT NULL,
  list_id integer NOT NULL,
  user_id uuid NOT NULL,
  role text DEFAULT 'editor'::text NOT NULL,
  joined_at timestamp with time zone DEFAULT now(),
  PRIMARY KEY (id),
  UNIQUE (list_id, user_id),
  FOREIGN KEY (list_id) REFERENCES public.lists(id) ON DELETE CASCADE,
  FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE,
  CHECK (role IN ('owner', 'editor', 'viewer'))
);

CREATE TABLE public.list_invites (
  id serial NOT NULL,
  token text NOT NULL,
  list_id integer NOT NULL,
  invited_by uuid NOT NULL,
  role text DEFAULT 'editor'::text NOT NULL,
  created_at timestamp with time zone DEFAULT now(),
  expires_at timestamp with time zone DEFAULT (now() + '7 days'::interval),
  used_at timestamp with time zone,
  used_by uuid,
  PRIMARY KEY (id),
  UNIQUE (token),
  FOREIGN KEY (list_id) REFERENCES public.lists(id) ON DELETE CASCADE,
  FOREIGN KEY (invited_by) REFERENCES public.users(id) ON DELETE CASCADE,
  FOREIGN KEY (used_by) REFERENCES public.users(id),
  CHECK (role IN ('owner', 'editor', 'viewer'))
);

CREATE TABLE public.purchase_history (
  id serial NOT NULL,
  list_id integer NOT NULL,
  name text NOT NULL,
  quantity integer DEFAULT 1 NOT NULL,
  purchased_at timestamp with time zone DEFAULT now(),
  PRIMARY KEY (id),
  FOREIGN KEY (list_id) REFERENCES public.lists(id) ON DELETE CASCADE
);

ALTER PUBLICATION supabase_realtime ADD TABLE public.lists, public.items, public.purchase_history;
