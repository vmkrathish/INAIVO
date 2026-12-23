import { z } from "zod";

const Id = z.string().uuid();
const Int = z.number().int();

export const RouteRow = z.object({
  id: Id, name: z.string(), code: z.string().nullable().optional(), description: z.string().nullable().optional(), active: z.boolean(),
  vehicleId: Id.nullable().optional(), vehicleName: z.string().nullable().optional(), responsibleUserId: Id.nullable().optional(), responsibleName: z.string().nullable().optional(),
  stopCount: Int, customerCount: Int, salesmanNames: z.array(z.string()),
});
export type RouteRow = z.infer<typeof RouteRow>;
export const RouteStop = z.object({
  id: Id, sequence: Int, name: z.string(), area: z.string().nullable().optional(), notes: z.string().nullable().optional(),
  customerId: Id.nullable().optional(), customerName: z.string().nullable().optional(), address: z.string().nullable().optional(),
});
export type RouteStop = z.infer<typeof RouteStop>;
export const RouteDetail = RouteRow.extend({ stops: z.array(RouteStop), salesmen: z.array(z.object({ id: Id, fullName: z.string(), phone: z.string().nullable().optional() })) });
export type RouteDetail = z.infer<typeof RouteDetail>;
export const RouteCustomer = z.object({
  id: Id, shopName: z.string(), ownerName: z.string(), address: z.string(), city: z.string(), postalCode: z.string(), phone: z.string(),
  latitude: z.number().nullable().optional(), longitude: z.number().nullable().optional(),
});
export type RouteCustomer = z.infer<typeof RouteCustomer>;
