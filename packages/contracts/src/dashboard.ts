import { z } from "zod";
import { MoneySchema } from "./common.ts";

const n = z.number().int();
export const Dashboard = z.object({
  route: z.object({ id: z.string(), name: z.string().nullable() }).optional(),
  products: z.object({ total: n, approved: n, pending: n, inactive: n, rejected: n }),
  people: z.object({ customers: n, officeStaff: n, salesmen: n, admins: n }),
  stock: z.object({
    godownPieces: n, godownCases: n.optional(), godownLoosePieces: n.optional(), lowStockThresholdCases: n, lowStockCount: n,
    lowStock: z.array(z.object({ productId: z.string().uuid(), productCode: z.string(), name: z.string(), pieces: n, cases: n.nullable(), casePieces: n.nullish() })),
    byCategory: z.array(z.object({ name: z.string(), pieces: n, cases: n.optional(), loosePieces: n.optional() })),
  }),
  approvals: z.object({ products: n, prices: n, changeRequests: n, stockInwards: n, total: n }),
  sales: z.object({ hasData: z.boolean(), orders: n, payments: n, invoicedTotal: MoneySchema, draftTotal: MoneySchema.optional(), draftCount: n.optional(), collectedTotal: MoneySchema,
    today: z.object({ invoicedTotal: MoneySchema, invoices: n, collectedTotal: MoneySchema, payments: n, orders: n }).optional(),
    openOrders: z.object({ total: n, waitingApproval: n, notDelivered: n }).optional() }),
  bestSellers: z.array(z.object({ productId: z.string().uuid(), productCode: z.string(), name: z.string(), pieces: n, casePieces: n.nullish() })),
  recentActivity: z.array(z.object({ at: z.string(), actor: z.string(), text: z.string() })).nullable(),
});
