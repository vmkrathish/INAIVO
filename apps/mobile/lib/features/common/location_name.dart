/// How a stock location is NAMED ON SCREEN. Display only: the stored location record, its id and every API value are untouched.
/// The pilot database still holds the seed name "[DEMO] Main godown"; people should read "Main Godown". Other names (for example "Vehicle TN52L1392") are unchanged.
/// Mirror of apps/web/src/lib/locationName.ts.
String locationLabel(Object? raw) {
  var t = '${raw ?? ''}'.trim();
  if (t.isEmpty) return '';
  t = t.replaceFirst(RegExp(r'^\[\s*demo\s*\]\s*', caseSensitive: false), '');
  return t.toLowerCase() == 'main godown' ? 'Main Godown' : t;
}
