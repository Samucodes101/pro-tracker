import type { Tables } from "@/integrations/supabase/types";

export const DOCUMENT_STATUSES = [
  "Draft",
  "In review",
  "Approved",
  "Changes requested",
  "Final",
] as const;

export type DocumentStatus = (typeof DOCUMENT_STATUSES)[number];
export type ProjectRecord = Tables<"projects">;
export type DocumentRecord = Tables<"documents">;

export function hasDuplicateDocumentName(name: string, namesInFolder: readonly string[]): boolean {
  const candidate = name.trim().toLowerCase();
  if (!candidate) return false;
  return namesInFolder.some((existing) => existing.trim().toLowerCase() === candidate);
}

export function getDocumentStatusCounts(
  documents: readonly Pick<DocumentRecord, "status">[],
): Record<DocumentStatus, number> {
  return DOCUMENT_STATUSES.reduce(
    (counts, status) => {
      counts[status] = documents.filter((document) => document.status === status).length;
      return counts;
    },
    {
      Draft: 0,
      "In review": 0,
      Approved: 0,
      "Changes requested": 0,
      Final: 0,
    } satisfies Record<DocumentStatus, number>,
  );
}

export function getVisibleProjectRoots(projects: readonly ProjectRecord[]): ProjectRecord[] {
  const visibleIds = new Set(projects.map((project) => project.id));
  return projects
    .filter((project) => project.parent_id === null || !visibleIds.has(project.parent_id))
    .sort((left, right) => left.name.localeCompare(right.name));
}

export function collectProjectDescendants(
  projects: readonly ProjectRecord[],
  rootId: string,
): string[] {
  const descendants = new Set([rootId]);
  let changed = true;
  while (changed) {
    changed = false;
    for (const project of projects) {
      if (project.parent_id && descendants.has(project.parent_id) && !descendants.has(project.id)) {
        descendants.add(project.id);
        changed = true;
      }
    }
  }
  return [...descendants];
}

export function filterDocuments(
  documents: readonly DocumentRecord[],
  projects: readonly ProjectRecord[],
  options: {
    query?: string;
    status?: string;
    projectId?: string;
    uploadedAfter?: string;
  },
): DocumentRecord[] {
  const projectNames = new Map(projects.map((project) => [project.id, project.name.toLowerCase()]));
  const query = options.query?.trim().toLowerCase() ?? "";

  return documents.filter((document) => {
    if (options.projectId && document.project_id !== options.projectId) return false;
    if (options.status && options.status !== "all" && document.status !== options.status) return false;
    if (options.uploadedAfter && document.created_at.slice(0, 10) < options.uploadedAfter) return false;
    if (!query) return true;

    const projectName = projectNames.get(document.project_id) ?? "";
    return (
      document.display_name.toLowerCase().includes(query) ||
      document.original_name.toLowerCase().includes(query) ||
      projectName.includes(query)
    );
  });
}