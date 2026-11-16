import { z } from "zod";
export const UploadPurpose = z.enum(["agency_logo", "product_image", "invoice_pdf", "return_evidence", "user_avatar", "announcement_asset"]);
export const UploadUrlRequest = z.object({
  purpose: UploadPurpose, filename: z.string().min(1).max(255), mimeType: z.string(), sizeBytes: z.number().int().positive(),
  entityType: z.string().optional(), entityId: z.string().uuid().optional(),
});
export const UploadUrlResponse = z.object({
  fileId: z.string().uuid(), bucket: z.string(), path: z.string(), uploadUrl: z.string().url(), token: z.string(), method: z.literal("PUT"),
  headers: z.record(z.string(), z.string()),
});
export const FileOut = z.object({ id: z.string().uuid(), bucketName: z.string(), originalFilename: z.string(), mimeType: z.string(), fileSizeBytes: z.number(), uploadStatus: z.string() });
export const DownloadUrlResponse = z.object({ fileId: z.string().uuid(), url: z.string().url(), expiresInSeconds: z.number(), filename: z.string(), mimeType: z.string() });

/** One request for every picture on a screen: a link per file, plus the ids that are unknown, not uploaded yet or not visible to this person. */
export const DownloadUrlsResponse = z.object({
  items: z.array(z.object({ fileId: z.string().uuid(), url: z.string().url(), expiresInSeconds: z.number() })),
  missing: z.array(z.string()),
});
export type DownloadUrlsResponse = z.infer<typeof DownloadUrlsResponse>;
