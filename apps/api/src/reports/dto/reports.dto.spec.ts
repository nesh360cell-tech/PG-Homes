import 'reflect-metadata';
import { validate } from 'class-validator';
import {
  CreateReportRunDto,
  ReportQueryDto,
  ReportRunListQueryDto,
} from './reports.dto';

describe('ReportQueryDto', () => {
  it('accepts ISO date filters while rejecting unknown query parameters', async () => {
    const query = Object.assign(new ReportQueryDto(), {
      propertyId: 'property-a',
      from: '2026-12-01',
      to: '2026-12-31',
    });

    await expect(
      validate(query, { whitelist: true, forbidNonWhitelisted: true }),
    ).resolves.toHaveLength(0);

    const unsupported = Object.assign(new ReportQueryDto(), {
      from: '2026-12-01',
      to: '2026-12-31',
      unexpected: 'value',
    });
    const errors = await validate(unsupported, {
      whitelist: true,
      forbidNonWhitelisted: true,
    });
    expect(errors.map(({ property }) => property)).toContain('unexpected');
  });

  it('rejects malformed or reversed date ranges', async () => {
    const malformed = Object.assign(new ReportQueryDto(), {
      from: 'not-a-date',
    });
    const reversed = Object.assign(new ReportQueryDto(), {
      from: '2026-12-31',
      to: '2026-12-01',
    });

    expect(await validate(malformed)).not.toHaveLength(0);
    expect(await validate(reversed)).not.toHaveLength(0);
  });

  it('validates report-run creation and paginated history filters', async () => {
    const create = Object.assign(new CreateReportRunDto(), {
      name: 'Monthly Collections',
      type: 'FINANCIAL',
      propertyId: 'property-a',
      from: '2026-12-01',
      to: '2026-12-31',
      propertyType: 'MENS_PG',
    });
    await expect(
      validate(create, { whitelist: true, forbidNonWhitelisted: true }),
    ).resolves.toHaveLength(0);

    const invalid = Object.assign(new CreateReportRunDto(), {
      name: 'Invalid report',
      type: 'PAYMENTS',
      from: '2026-12-31',
      to: '2026-12-01',
      unexpected: 'organization-a',
    });
    const errors = await validate(invalid, {
      whitelist: true,
      forbidNonWhitelisted: true,
    });
    expect(errors.map(({ property }) => property)).toEqual(
      expect.arrayContaining(['type', 'to', 'unexpected']),
    );

    const list = Object.assign(new ReportRunListQueryDto(), {
      page: 2,
      limit: 5,
      propertyId: 'property-a',
    });
    await expect(
      validate(list, { whitelist: true, forbidNonWhitelisted: true }),
    ).resolves.toHaveLength(0);
  });
});
