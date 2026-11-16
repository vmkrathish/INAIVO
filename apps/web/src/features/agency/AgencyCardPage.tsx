import { useQuery } from "@tanstack/react-query";
import { AgencyCard } from "@inaivo/contracts";
import { api } from "../../lib/api.ts";
import { initials } from "../../lib/format.ts";
import { RefreshProfile } from "./RefreshProfile.tsx";
import { Card, ErrorState, PageHeader, PageLoader, SignedImage, Viewable } from "../../components/ui.tsx";

/** Office staff, salesmen and customers: a static identity card for the agency. Nothing here can be edited, and a row with no value is not shown. */
export function AgencyCardPage() {
  const q = useQuery({ queryKey: ["agency", "profile"], queryFn: () => api("/agency/profile", {}, AgencyCard), retry: false });
  if (q.isLoading) return <PageLoader label="Loading agency profile" />;
  if (q.isError || !q.data) return <Card><ErrorState error={q.error} onRetry={() => q.refetch()} /></Card>;
  const a = q.data;
  const rows: [string, string | null | undefined][] = [["Proprietor", a.ownerName], ["Legal name", a.legalName && a.legalName !== a.displayName ? a.legalName : null], ["GSTIN", a.gstin], ["UPI ID", a.upiId], ["UPI payee name", a.upiPayeeName], ["Phone", a.phone], ["Email", a.email], ["Address", a.addressBlock]];
  return (
    <>
      <PageHeader title="Agency profile" subtitle="Who we trade as." actions={<RefreshProfile />} />
      <Card className="x-agency-card">
        <div className="x-agency-card-head">
          <Viewable fileId={a.logoFileId} label={`${a.displayName} logo`}><span className="x-agency-card-logo"><SignedImage fileId={a.logoFileId} alt={`${a.displayName} logo`} fallback={<span aria-hidden="true">{initials(a.displayName)}</span>} /></span></Viewable>
          <div style={{ minWidth: 0 }}><h2 className="x-agency-card-name">{a.displayName}</h2>{a.ownerName && <div className="muted">Proprietor: {a.ownerName}</div>}</div>
        </div>
        <dl className="x-agency-card-list">
          {rows.filter(([, v]) => !!v).map(([k, v]) => <div key={k}><dt>{k}</dt><dd>{v}</dd></div>)}
        </dl>
      </Card>
    </>
  );
}
