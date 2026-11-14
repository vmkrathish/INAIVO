import { useAuth } from "./auth-store.ts";
/** UI visibility only. FastAPI enforces every permission again on the server, and the database enforces it a third time with row-level security. */
export function useCan() {
  const perms = useAuth(s => s.user?.permissions) ?? [];
  return (p: string) => perms.includes(p);
}
