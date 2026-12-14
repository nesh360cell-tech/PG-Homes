import 'reflect-metadata';
import { plainToInstance } from 'class-transformer';
import { validateSync } from 'class-validator';
import { ChangeRequestQueryDto } from './change-request.dto';

describe('ChangeRequestQueryDto', () => {
  it('accepts supported search, action, status, and date filters', () => {
    const query = plainToInstance(ChangeRequestQueryDto, {
      propertyId: 'property-a',
      search: ' room ',
      action: 'MODIFY',
      status: 'PENDING',
      from: '2026-02-01',
      to: '2026-02-28',
      page: '2',
      limit: '10',
    });

    expect(validateSync(query)).toHaveLength(0);
    expect(query.search).toBe('room');
  });

  it('rejects invalid action, status, dates, and reversed date ranges', () => {
    const query = plainToInstance(ChangeRequestQueryDto, {
      action: 'UPDATE',
      status: 'OPEN',
      from: '2026-03-02',
      to: '2026-03-01',
    });

    expect(validateSync(query).map((error) => error.property)).toEqual(
      expect.arrayContaining(['action', 'status', 'to']),
    );
  });
});
