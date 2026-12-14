/** Paise -> "₹8,000" / "₹1,25,000.50" using Indian digit grouping. */
export function formatRupees(paise: bigint | number): string {
  const total = typeof paise === "bigint" ? paise : BigInt(Math.round(paise));
  const negative = total < 0n;
  const abs = negative ? -total : total;
  const rupees = abs / 100n;
  const fraction = abs % 100n;
  const digits = rupees.toString();
  let grouped: string;
  if (digits.length <= 3) {
    grouped = digits;
  } else {
    const last3 = digits.slice(-3);
    const rest = digits.slice(0, -3).replace(/\B(?=(\d{2})+(?!\d))/g, ",");
    grouped = `${rest},${last3}`;
  }
  const decimals =
    fraction === 0n ? "" : `.${fraction.toString().padStart(2, "0")}`;
  return `${negative ? "-" : ""}₹${grouped}${decimals}`;
}

const MONTHS = [
  "Jan",
  "Feb",
  "Mar",
  "Apr",
  "May",
  "Jun",
  "Jul",
  "Aug",
  "Sep",
  "Oct",
  "Nov",
  "Dec",
];

/** For dates the billing code stores as a UTC calendar day (invoice dueAt). */
export function formatUtcDay(date: Date): string {
  return `${date.getUTCDate()} ${MONTHS[date.getUTCMonth()]} ${date.getUTCFullYear()}`;
}

/** For timestamps that should read as an India calendar date. */
export function formatIstDate(date: Date): string {
  const t = new Date(date.getTime() + 5.5 * 60 * 60 * 1000);
  return formatUtcDay(t);
}
