import { useMutation, useQueryClient, type QueryClient } from "@tanstack/react-query";
import { Button, errorText, forgetPictureLinks, useToast } from "../../components/ui.tsx";

/** Fetches the latest saved profile from the server and drops every remembered picture link, so the header, this page and the invoice preview all show what is saved now. */
export async function refreshAgency(qc: QueryClient): Promise<void> {
  forgetPictureLinks();
  await qc.invalidateQueries({ queryKey: ["signed-url"], refetchType: "none" });
  qc.removeQueries({ queryKey: ["signed-url"], type: "inactive" });
  await qc.refetchQueries({ queryKey: ["agency"] }, { throwOnError: true });
  await qc.invalidateQueries({ queryKey: ["signed-url"] });
}

export function RefreshProfile() {
  const qc = useQueryClient(), toast = useToast();
  const m = useMutation({ mutationFn: () => refreshAgency(qc), onSuccess: () => toast.success("Agency profile refreshed."), onError: e => toast.error(`Could not refresh: ${errorText(e)}`) });
  return <Button variant="secondary" icon="refresh" loading={m.isPending} onClick={() => m.mutate()}>{m.isPending ? "Refreshing…" : "Refresh"}</Button>;
}
