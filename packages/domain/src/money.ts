/**
 * Money is held as a whole number of paise in a bigint. No floating point anywhere.
 * Rounding policy (single, project-wide): round half up to the nearest paisa.
 */
export type Paise = bigint;

/** Integer division of two non-negative bigints, rounding half up. */
export function divRoundHalfUp(numerator: bigint, denominator: bigint): bigint {
  if (denominator <= 0n) throw new RangeError("Denominator must be positive");
  if (numerator < 0n) throw new RangeError("Numerator must not be negative");
  return (2n * numerator + denominator) / (2n * denominator);
}

/** Parse a rupee amount typed by a person ("300", "166.67", "1,84,500.5") into paise. */
export function parseRupees(input: string): Paise {
  const cleaned = input.replace(/[₹,\s]/g, "");
  if (!/^\d+(\.\d{1,2})?$/.test(cleaned)) {
    throw new RangeError(`Not a valid rupee amount: "${input}"`);
  }
  const [rupees, fraction = ""] = cleaned.split(".");
  return BigInt(rupees) * 100n + BigInt(fraction.padEnd(2, "0"));
}

/** Format paise with Indian digit grouping: 18450000n -> "₹1,84,500.00". */
export function formatINR(amount: Paise): string {
  const negative = amount < 0n;
  const abs = negative ? -amount : amount;
  const rupees = (abs / 100n).toString();
  const paise = (abs % 100n).toString().padStart(2, "0");
  const last3 = rupees.slice(-3);
  const rest = rupees.slice(0, -3);
  const grouped = rest ? rest.replace(/\B(?=(\d{2})+(?!\d))/g, ",") + "," + last3 : last3;
  return `${negative ? "-" : ""}₹${grouped}.${paise}`;
}
