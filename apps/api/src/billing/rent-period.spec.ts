import { proratedRent, rentPeriodEnd, rentPeriodStart } from './rent-period';

describe('rent period calculations', () => {
  it('clamps a month-end check-in without drifting the anchor day', () => {
    const checkIn = new Date('2025-01-31T00:00:00.000Z');
    const february = rentPeriodEnd(checkIn, 31);

    expect(february.toISOString()).toBe('2025-02-28T00:00:00.000Z');
    expect(rentPeriodEnd(february, 31).toISOString()).toBe(
      '2025-03-31T00:00:00.000Z',
    );
    expect(
      rentPeriodStart(
        checkIn,
        new Date('2025-03-12T00:00:00.000Z'),
        31,
      ).toISOString(),
    ).toBe('2025-02-28T00:00:00.000Z');
  });

  it('prorates the final partial period in integer paise', () => {
    expect(
      proratedRent(
        31000n,
        new Date('2025-01-31T00:00:00.000Z'),
        new Date('2025-02-14T00:00:00.000Z'),
        new Date('2025-02-28T00:00:00.000Z'),
      ),
    ).toBe(15500n);
    expect(
      proratedRent(
        31000n,
        new Date('2025-01-31T00:00:00.000Z'),
        new Date('2025-01-31T00:00:00.000Z'),
        new Date('2025-02-28T00:00:00.000Z'),
      ),
    ).toBe(0n);
  });
});
