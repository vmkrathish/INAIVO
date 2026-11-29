/** How a stock location is NAMED ON SCREEN. Display only: the stored location record, its id and every API value are untouched.
 *  The pilot database still holds the seed name "[DEMO] Main godown"; people should read "Main Godown". Other names ("Vehicle TN52L1392") are unchanged.
 *  Mirror of apps/mobile/lib/features/common/location_name.dart. */
export function locationLabel(raw: string | null | undefined): string {
  const t = (raw ?? "").trim().replace(/^\[\s*demo\s*\]\s*/i, "");
  return t.toLowerCase() === "main godown" ? "Main Godown" : t;
}
