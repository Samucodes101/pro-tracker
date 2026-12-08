CREATE TABLE public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email text NOT NULL,
  display_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT ON public.profiles TO authenticated;
GRANT UPDATE (display_name) ON public.profiles TO authenticated;
GRANT ALL ON public.profiles TO service_role;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.projects (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL CHECK (length(trim(name)) BETWEEN 1 AND 120),
  parent_id uuid REFERENCES public.projects(id) ON DELETE CASCADE,
  created_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.projects TO authenticated;
GRANT ALL ON public.projects TO service_role;
ALTER TABLE public.projects ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.project_shares (
  project_id uuid NOT NULL REFERENCES public.projects(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  granted_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (project_id, user_id),
  CHECK (user_id <> granted_by)
);
GRANT SELECT, INSERT, DELETE ON public.project_shares TO authenticated;
GRANT ALL ON public.project_shares TO service_role;
ALTER TABLE public.project_shares ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  project_id uuid NOT NULL REFERENCES public.projects(id) ON DELETE CASCADE,
  original_name text NOT NULL CHECK (length(trim(original_name)) BETWEEN 1 AND 255),
  display_name text NOT NULL CHECK (length(trim(display_name)) BETWEEN 1 AND 255),
  mime_type text NOT NULL DEFAULT 'application/octet-stream',
  size_bytes bigint NOT NULL CHECK (size_bytes >= 0),
  storage_path text NOT NULL UNIQUE,
  status text NOT NULL DEFAULT 'Draft' CHECK (status IN ('Draft', 'In review', 'Approved', 'Changes requested', 'Final')),
  uploaded_by uuid NOT NULL,
  updated_by uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.documents TO authenticated;
GRANT ALL ON public.documents TO service_role;
ALTER TABLE public.documents ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.document_status_history (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  document_id uuid NOT NULL REFERENCES public.documents(id) ON DELETE CASCADE,
  project_id uuid NOT NULL REFERENCES public.projects(id) ON DELETE CASCADE,
  previous_status text,
  new_status text NOT NULL CHECK (new_status IN ('Draft', 'In review', 'Approved', 'Changes requested', 'Final')),
  changed_by uuid NOT NULL,
  changed_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT ON public.document_status_history TO authenticated;
GRANT ALL ON public.document_status_history TO service_role;
ALTER TABLE public.document_status_history ENABLE ROW LEVEL SECURITY;

CREATE UNIQUE INDEX profiles_email_lower_key ON public.profiles (lower(email));
CREATE INDEX projects_parent_id_idx ON public.projects (parent_id);
CREATE INDEX project_shares_user_id_idx ON public.project_shares (user_id);
CREATE INDEX documents_project_created_idx ON public.documents (project_id, created_at DESC);
CREATE INDEX documents_status_idx ON public.documents (status);
CREATE UNIQUE INDEX documents_project_display_name_lower_key ON public.documents (project_id, lower(display_name));
CREATE INDEX status_history_document_changed_idx ON public.document_status_history (document_id, changed_at DESC);
CREATE INDEX status_history_project_changed_idx ON public.document_status_history (project_id, changed_at DESC);

CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.set_updated_at() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_updated_at() TO service_role;

CREATE TRIGGER profiles_set_updated_at
BEFORE UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER projects_set_updated_at
BEFORE UPDATE ON public.projects
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER documents_set_updated_at
BEFORE UPDATE ON public.documents
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE OR REPLACE FUNCTION public.sync_profile_from_auth()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  auth_display_name text;
BEGIN
  auth_display_name := coalesce(
    NEW.raw_user_meta_data ->> 'display_name',
    NEW.raw_user_meta_data ->> 'full_name',
    NEW.raw_user_meta_data ->> 'name',
    ''
  );
  INSERT INTO public.profiles (id, email, display_name)
  VALUES (NEW.id, coalesce(NEW.email, ''), auth_display_name)
  ON CONFLICT (id) DO UPDATE
    SET email = excluded.email,
        display_name = CASE
          WHEN public.profiles.display_name = '' THEN excluded.display_name
          ELSE public.profiles.display_name
        END,
        updated_at = now();
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.sync_profile_from_auth() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.sync_profile_from_auth() TO service_role;
CREATE TRIGGER sync_profile_from_auth_user
AFTER INSERT OR UPDATE OF email, raw_user_meta_data ON auth.users
FOR EACH ROW EXECUTE FUNCTION public.sync_profile_from_auth();

CREATE OR REPLACE FUNCTION public.can_manage_project(_user_id uuid, _project_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  WITH RECURSIVE ancestors AS (
    SELECT p.id, p.parent_id, p.created_by
    FROM public.projects AS p
    WHERE p.id = _project_id
    UNION
    SELECT parent.id, parent.parent_id, parent.created_by
    FROM public.projects AS parent
    JOIN ancestors AS child ON child.parent_id = parent.id
  )
  SELECT _user_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM ancestors WHERE created_by = _user_id
  );
$$;
REVOKE ALL ON FUNCTION public.can_manage_project(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_manage_project(uuid, uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.can_view_project(_user_id uuid, _project_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  WITH RECURSIVE ancestors AS (
    SELECT p.id, p.parent_id, p.created_by
    FROM public.projects AS p
    WHERE p.id = _project_id
    UNION
    SELECT parent.id, parent.parent_id, parent.created_by
    FROM public.projects AS parent
    JOIN ancestors AS child ON child.parent_id = parent.id
  )
  SELECT _user_id IS NOT NULL AND EXISTS (
    SELECT 1
    FROM ancestors AS folder
    WHERE folder.created_by = _user_id
       OR EXISTS (
         SELECT 1 FROM public.project_shares AS share
         WHERE share.project_id = folder.id AND share.user_id = _user_id
       )
  );
$$;
REVOKE ALL ON FUNCTION public.can_view_project(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_view_project(uuid, uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.find_share_recipient(_project_id uuid, _email text)
RETURNS TABLE (user_id uuid, display_name text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT profile.id, profile.display_name
  FROM public.profiles AS profile
  WHERE public.can_manage_project(auth.uid(), _project_id)
    AND lower(profile.email) = lower(trim(_email))
    AND profile.id <> auth.uid()
  LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public.find_share_recipient(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.find_share_recipient(uuid, text) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.validate_document_storage_path()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF NEW.storage_path !~* (
    '^' || NEW.project_id::text || '/' || NEW.id::text || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  ) THEN
    RAISE EXCEPTION 'Invalid document storage path';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.validate_document_storage_path() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.validate_document_storage_path() TO service_role;
CREATE TRIGGER documents_validate_storage_path
BEFORE INSERT ON public.documents
FOR EACH ROW EXECUTE FUNCTION public.validate_document_storage_path();

CREATE OR REPLACE FUNCTION public.protect_document_metadata()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.project_id IS DISTINCT FROM OLD.project_id
     OR NEW.original_name IS DISTINCT FROM OLD.original_name
     OR NEW.mime_type IS DISTINCT FROM OLD.mime_type
     OR NEW.size_bytes IS DISTINCT FROM OLD.size_bytes
     OR NEW.storage_path IS DISTINCT FROM OLD.storage_path
     OR NEW.uploaded_by IS DISTINCT FROM OLD.uploaded_by
     OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'Uploaded document metadata cannot be changed';
  END IF;
  NEW.updated_by := auth.uid();
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.protect_document_metadata() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.protect_document_metadata() TO service_role;
CREATE TRIGGER documents_protect_metadata
BEFORE UPDATE ON public.documents
FOR EACH ROW EXECUTE FUNCTION public.protect_document_metadata();

CREATE OR REPLACE FUNCTION public.record_document_status_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.document_status_history (document_id, project_id, previous_status, new_status, changed_by)
    VALUES (NEW.id, NEW.project_id, NULL, NEW.status, NEW.updated_by);
  ELSIF NEW.status IS DISTINCT FROM OLD.status THEN
    INSERT INTO public.document_status_history (document_id, project_id, previous_status, new_status, changed_by)
    VALUES (NEW.id, NEW.project_id, OLD.status, NEW.status, NEW.updated_by);
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.record_document_status_change() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_document_status_change() TO service_role;
CREATE TRIGGER documents_record_status_change
AFTER INSERT OR UPDATE OF status ON public.documents
FOR EACH ROW EXECUTE FUNCTION public.record_document_status_change();

CREATE OR REPLACE FUNCTION public.can_access_document_object(_user_id uuid, _name text, _manage boolean)
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  path_parts text[];
  project_uuid uuid;
  document_uuid uuid;
BEGIN
  path_parts := string_to_array(_name, '/');
  IF coalesce(array_length(path_parts, 1), 0) <> 3
     OR coalesce(path_parts[1], '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     OR coalesce(path_parts[2], '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     OR coalesce(path_parts[3], '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    RETURN false;
  END IF;
  project_uuid := path_parts[1]::uuid;
  document_uuid := path_parts[2]::uuid;
  RETURN EXISTS (
    SELECT 1 FROM public.documents AS document
    WHERE document.id = document_uuid
      AND document.project_id = project_uuid
  ) AND CASE
    WHEN _manage THEN public.can_manage_project(_user_id, project_uuid)
    ELSE public.can_view_project(_user_id, project_uuid)
  END;
END;
$$;
REVOKE ALL ON FUNCTION public.can_access_document_object(uuid, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_access_document_object(uuid, text, boolean) TO authenticated, service_role;

CREATE POLICY profiles_select_self ON public.profiles
FOR SELECT TO authenticated USING (id = auth.uid());
CREATE POLICY profiles_update_self ON public.profiles
FOR UPDATE TO authenticated USING (id = auth.uid()) WITH CHECK (id = auth.uid());

CREATE POLICY projects_select_visible ON public.projects
FOR SELECT TO authenticated USING (public.can_view_project(auth.uid(), id));
CREATE POLICY projects_insert_managed ON public.projects
FOR INSERT TO authenticated WITH CHECK (
  created_by = auth.uid()
  AND (parent_id IS NULL OR public.can_manage_project(auth.uid(), parent_id))
);
CREATE POLICY projects_update_managed ON public.projects
FOR UPDATE TO authenticated
USING (public.can_manage_project(auth.uid(), id))
WITH CHECK (
  created_by = auth.uid()
  AND public.can_manage_project(auth.uid(), id)
  AND (parent_id IS NULL OR public.can_manage_project(auth.uid(), parent_id))
);
CREATE POLICY projects_delete_managed ON public.projects
FOR DELETE TO authenticated USING (public.can_manage_project(auth.uid(), id));

CREATE POLICY project_shares_select_managed ON public.project_shares
FOR SELECT TO authenticated USING (public.can_manage_project(auth.uid(), project_id));
CREATE POLICY project_shares_insert_managed ON public.project_shares
FOR INSERT TO authenticated WITH CHECK (
  granted_by = auth.uid()
  AND user_id <> auth.uid()
  AND public.can_manage_project(auth.uid(), project_id)
);
CREATE POLICY project_shares_delete_managed ON public.project_shares
FOR DELETE TO authenticated USING (public.can_manage_project(auth.uid(), project_id));

CREATE POLICY documents_select_visible ON public.documents
FOR SELECT TO authenticated USING (public.can_view_project(auth.uid(), project_id));
CREATE POLICY documents_insert_managed ON public.documents
FOR INSERT TO authenticated WITH CHECK (
  uploaded_by = auth.uid()
  AND updated_by = auth.uid()
  AND public.can_manage_project(auth.uid(), project_id)
);
CREATE POLICY documents_update_managed ON public.documents
FOR UPDATE TO authenticated
USING (public.can_manage_project(auth.uid(), project_id))
WITH CHECK (
  updated_by = auth.uid()
  AND public.can_manage_project(auth.uid(), project_id)
);
CREATE POLICY documents_delete_managed ON public.documents
FOR DELETE TO authenticated USING (public.can_manage_project(auth.uid(), project_id));

CREATE POLICY status_history_select_visible ON public.document_status_history
FOR SELECT TO authenticated USING (public.can_view_project(auth.uid(), project_id));

CREATE POLICY project_documents_select ON storage.objects
FOR SELECT TO authenticated
USING (
  bucket_id = 'project-documents'
  AND public.can_access_document_object(auth.uid(), name, false)
);
CREATE POLICY project_documents_insert ON storage.objects
FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'project-documents'
  AND public.can_access_document_object(auth.uid(), name, true)
);
CREATE POLICY project_documents_update ON storage.objects
FOR UPDATE TO authenticated
USING (
  bucket_id = 'project-documents'
  AND public.can_access_document_object(auth.uid(), name, true)
)
WITH CHECK (
  bucket_id = 'project-documents'
  AND public.can_access_document_object(auth.uid(), name, true)
);
CREATE POLICY project_documents_delete ON storage.objects
FOR DELETE TO authenticated
USING (
  bucket_id = 'project-documents'
  AND public.can_access_document_object(auth.uid(), name, true)
);