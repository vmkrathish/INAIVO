// GENERATED from packages/contracts/src/banks.ts by `npm run gen:banks` (packages/contracts). Do not edit by hand.
// Source: RBI lists of scheduled commercial, small-finance and payments banks; reviewed 2026-11-29. A custom bank name is always allowed.
class BankEntry {
  const BankEntry(this.name, this.ifscPrefix);
  final String name;
  final String ifscPrefix;
}

const bankDirectoryReviewed = '2026-11-29';

const List<BankEntry> bankDirectory = [
  BankEntry('State Bank of India', 'SBIN'),
  BankEntry('Punjab National Bank', 'PUNB'),
  BankEntry('Bank of Baroda', 'BARB'),
  BankEntry('Canara Bank', 'CNRB'),
  BankEntry('Union Bank of India', 'UBIN'),
  BankEntry('Bank of India', 'BKID'),
  BankEntry('Indian Bank', 'IDIB'),
  BankEntry('Central Bank of India', 'CBIN'),
  BankEntry('Indian Overseas Bank', 'IOBA'),
  BankEntry('UCO Bank', 'UCBA'),
  BankEntry('Bank of Maharashtra', 'MAHB'),
  BankEntry('Punjab & Sind Bank', 'PSIB'),
  BankEntry('IDBI Bank', 'IBKL'),
  BankEntry('HDFC Bank', 'HDFC'),
  BankEntry('ICICI Bank', 'ICIC'),
  BankEntry('Axis Bank', 'UTIB'),
  BankEntry('Kotak Mahindra Bank', 'KKBK'),
  BankEntry('IndusInd Bank', 'INDB'),
  BankEntry('Yes Bank', 'YESB'),
  BankEntry('IDFC FIRST Bank', 'IDFB'),
  BankEntry('Federal Bank', 'FDRL'),
  BankEntry('South Indian Bank', 'SIBL'),
  BankEntry('Karur Vysya Bank', 'KVBL'),
  BankEntry('Tamilnad Mercantile Bank', 'TMBL'),
  BankEntry('City Union Bank', 'CIUB'),
  BankEntry('Karnataka Bank', 'KARB'),
  BankEntry('Dhanlaxmi Bank', 'DLXB'),
  BankEntry('RBL Bank', 'RATN'),
  BankEntry('Bandhan Bank', 'BDBL'),
  BankEntry('CSB Bank', 'CSBK'),
  BankEntry('Jammu & Kashmir Bank', 'JAKA'),
  BankEntry('DCB Bank', 'DCBL'),
  BankEntry('Nainital Bank', 'NTBL'),
  BankEntry('AU Small Finance Bank', 'AUBL'),
  BankEntry('Equitas Small Finance Bank', 'ESFB'),
  BankEntry('Ujjivan Small Finance Bank', 'USFB'),
  BankEntry('ESAF Small Finance Bank', 'ESMF'),
  BankEntry('Utkarsh Small Finance Bank', 'UTKS'),
  BankEntry('Jana Small Finance Bank', 'JSFB'),
  BankEntry('Suryoday Small Finance Bank', 'SURY'),
  BankEntry('India Post Payments Bank', 'IPOS'),
  BankEntry('Airtel Payments Bank', 'AIRP'),
  BankEntry('Paytm Payments Bank', 'PYTM'),
];
