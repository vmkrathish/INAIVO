/// Cases first, then pieces, without repeating the total: "24 cases + 18 pieces".
String reportCasesText(int cases, int loose) => [
      if (cases > 0) '$cases ${cases == 1 ? 'case' : 'cases'}',
      if (loose > 0 || cases == 0) '$loose ${loose == 1 ? 'piece' : 'pieces'}',
    ].join(' + ');

String reportQtyText(int pieces, int? perCase) => perCase == null || perCase < 1 ? reportCasesText(0, pieces) : reportCasesText(pieces ~/ perCase, pieces % perCase);
