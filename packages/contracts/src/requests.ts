import { z } from "zod";
import { MoneySchema } from "./common.ts";

const Id = z.string().uuid();
const Int = z.number().int();
const Txt = z.string().nullable().optional();

/** What office staff, salesmen and customers see of the agency: identity only. Missing values are absent or null and the screens hide that row. */
export const AgencyCard = z.object({
  displayName: z.string(), legalName: Txt, ownerName: Txt, gstin: Txt, upiId: Txt, upiPayeeName: Txt, phone: Txt, email: Txt, addressBlock: Txt, logoFileId: Id.nullable().optional(),
});
export type AgencyCard = z.infer<typeof AgencyCard>;
/** The few fields the header needs; both the full profile (administrator) and the card satisfy it. */
export const AgencyHeader = z.object({ displayName: z.string(), ownerName: Txt, logoFileId: Id.nullable().optional() });

export const RequestStatus = z.enum(["PENDING", "APPROVED", "REJECTED", "RETURNED"]);
export const CustomerRequestType = z.enum(["NEW_CUSTOMER", "LOCATION_UPDATE"]);
export const CustomerRequestEvent = z.object({ id: Id, event: z.string(), note: Txt, createdAt: z.string(), actorName: Txt });
export const CustomerRequest = z.object({
  id: Id, requestNumber: z.string(), requestType: CustomerRequestType, status: RequestStatus, requestedAt: z.string(), requestedBy: Id, requestedByName: Txt, requestedByRole: Txt,
  customerId: Id.nullable().optional(), customerShopName: Txt, shopName: Txt, ownerName: Txt, phone: Txt, altPhone: Txt, address: Txt, city: Txt, district: Txt, state: Txt, postalCode: Txt, gstin: Txt,
  routeId: Id.nullable().optional(), routeName: Txt, latitude: Txt, longitude: Txt, notes: Txt, reviewedBy: Id.nullable().optional(), reviewedByName: Txt, reviewedAt: Txt, reviewNote: Txt, updatedAt: Txt,
  /** Server decisions: may THIS user correct it (the person who raised it, while PENDING or RETURNED, once migration 0059 is applied) or decide it (a reviewer, while PENDING). */
  editable: z.boolean().optional(), decidable: z.boolean().optional(),
});
export type CustomerRequest = z.infer<typeof CustomerRequest>;
export const CustomerRequestDetail = CustomerRequest.extend({ events: z.array(CustomerRequestEvent), currentLatitude: Txt, currentLongitude: Txt, createdCustomerId: Id.nullable().optional() });
export type CustomerRequestDetail = z.infer<typeof CustomerRequestDetail>;
export const CustomerRequestList = z.object({ items: z.array(CustomerRequest), total: Int, pending: Int, approved: Int.optional(), rejected: Int.optional(), returned: Int.optional() });

/** Staff see the review queues; a salesman sees his own open items. The server decides which keys apply. */
export const RequestCounts = z.object({ customerRequestsPending: Int.optional() });
export type RequestCounts = z.infer<typeof RequestCounts>;

export const VehicleFlowRow = z.object({
  productId: Id, productCode: z.string(), productName: z.string(), piecesPerCase: Int.nullable().optional(),
  loaded: Int, unloaded: Int, sold: Int, returned: Int, damaged: Int, adjusted: Int, currentPieces: Int, availablePieces: Int,
});
export type VehicleFlowRow = z.infer<typeof VehicleFlowRow>;
export const MyMovement = z.object({ id: Id, createdAt: z.string(), movementType: z.string(), quantityDeltaPieces: Int, referenceType: Txt, productName: z.string(), productCode: z.string(), casePieces: Int.nullish() });
export const MyMovementList = z.object({ items: z.array(MyMovement), total: Int });

/** The salesman's read-only product master: identity only, never a price. */
export const MasterProduct = z.object({ id: Id, productCode: z.string(), name: z.string(), category: Txt, brand: Txt, manufacturer: Txt, piecesPerCase: Int.nullable().optional(), retailerCasePrice: MoneySchema.nullable().optional() });
