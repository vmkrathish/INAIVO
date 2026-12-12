import { useQueryClient } from "@tanstack/react-query";
import { Badge } from "../../components/ui.tsx";
import { apiBlob } from "../../lib/api.ts";
import { fromPaise, money, toPaise } from "../../lib/format.ts";
import { formatQty, pieceRatePaise } from "../../lib/qty.ts";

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

/** Quantity in the combined notation the invoice prints: "3" = 3 cases, "5.02" = 5 cases + 2 pieces, "0.03" = 3 loose pieces. Mirrors the server's PDF. */
export function qtyText(pieces: number, perCase: number | null | undefined, _complementary = false): string {
  return formatQty(pieces, perCase);
}

/** ₹ with Indian digit grouping: the same presentation as every other amount in the app. */
export const rs = (v: string | null | undefined) => (v == null ? "—" : money(v));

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

/** Prints the server-rendered PDF itself (the same A4 file as Preview and Download) through a hidden frame: the browser's PDF viewer prints it with no page headers, footers or HTML restyling.
 *  Where the browser cannot print from a frame, the PDF opens in a tab instead, so the person can print it from there. Nothing is uploaded or stored. */
export function printPdfBlob(blob: Blob): Promise<"printed" | "opened"> {
  return new Promise(resolve => {
    const url = URL.createObjectURL(blob), frame = document.createElement("iframe");
    frame.setAttribute("aria-hidden", "true"); frame.title = "Invoice PDF for printing";
    frame.style.cssText = "position:fixed;right:0;bottom:0;width:0;height:0;border:0;visibility:hidden";
    const cleanup = () => { frame.remove(); URL.revokeObjectURL(url); };
    const fallback = () => { window.open(url, "_blank", "noopener"); setTimeout(cleanup, 60_000); resolve("opened"); };
    frame.onload = () => {
      try { frame.contentWindow?.focus(); frame.contentWindow?.print(); setTimeout(cleanup, 60_000); resolve("printed"); } catch { fallback(); }
    };
    frame.src = url;
    document.body.appendChild(frame);
  });
}

/** Piece rate for a line stored before per-piece figures were kept: case rate / pieces per case, to the paisa (display only; the stored amount is never recomputed). */
export function derivedPieceRate(ratePerCase: string | null | undefined, perCase: number | null | undefined): string | null {
  const p = toPaise(ratePerCase ?? undefined);
  return p === null ? null : fromPaise(pieceRatePaise(p, perCase ?? 1));
}
