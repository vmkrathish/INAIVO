import { useQueryClient } from "@tanstack/react-query";
import { Badge } from "../../components/ui.tsx";
import { apiBlob } from "../../lib/api.ts";
import { money } from "../../lib/format.ts";

/** One cache root for invoices. Changing an invoice also refreshes the order list (an order shows its invoice) and the dashboard. */
export const INV = "invoices";
export const live = { refetchInterval: 30_000, refetchOnWindowFocus: true, staleTime: 5_000 } as const;

export function useInvoicesRefresh() {
  const qc = useQueryClient();
  return () => { for (const k of [INV, "orders", "dashboard", "requests"]) qc.invalidateQueries({ queryKey: [k] }); };
}

const TONE: Record<string, ["" | "success" | "warn" | "danger" | "info", string]> = {
  DRAFT: ["", "Draft"], ISSUED: ["info", "Issued"], PARTIALLY_PAID: ["warn", "Part paid"], PAID: ["success", "Paid"], CANCELLED: ["danger", "Cancelled"],
};
export const InvoiceBadge = ({ status }: { status: string }) => { const [tone, label] = TONE[status] ?? ["", status]; return <Badge tone={tone}>{label}</Badge>; };

/** Quantity as the SRS invoice prints it: whole cases "03", cases and loose pieces "02.06". Mirrors the server's PDF. */
export function qtyText(pieces: number, perCase: number | null | undefined, complementary = false): string {
  const n = Math.max(perCase ?? 1, 1), cases = Math.floor(pieces / n), loose = pieces % n, two = (v: number) => String(v).padStart(2, "0");
  if (loose === 0) return complementary ? `${cases}.0` : two(cases);
  return cases === 0 ? `0.${two(loose)}` : `${two(cases)}.${two(loose)}`;
}

/** "Rs." with Indian digit grouping, as printed on the invoice. */
export const rs = (v: string | null | undefined) => (v == null ? "—" : money(v).replace("₹", "Rs."));

export function fileName(number: string | null | undefined) { return `${(number ?? "invoice-draft").replace(/[^A-Za-z0-9._-]+/g, "_")}.pdf`; }

/** The invoice PDF as a blob, fetched with the person's own sign-in (it is never a public link). */
export async function fetchPdf(id: string, download: boolean): Promise<Blob> {
  const blob = await apiBlob(`/invoices/${id}/pdf${download ? "?download=true" : ""}`);
  if (!blob) throw new Error("The PDF could not be prepared. Please try again.");
  return blob;
}

export function saveBlob(blob: Blob, name: string) {
  const url = URL.createObjectURL(blob), a = document.createElement("a");
  a.href = url; a.download = name; document.body.appendChild(a); a.click(); a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 10_000);
}
