import 'reflect-metadata';
import { plainToInstance } from 'class-transformer';
import { validateSync } from 'class-validator';
import { CreatePropertyDto, UpdatePropertyDto } from './property.dto';

describe('property metadata DTOs', () => {
  it('accepts HTTPS image URLs and supported property types', () => {
    const input = plainToInstance(CreatePropertyDto, {
      name: 'Oak Tree Homes',
      imageUrl: 'https://images.example.test/property.jpg',
      type: 'WOMENS_PG',
    });

    expect(validateSync(input)).toHaveLength(0);
  });

  it('rejects non-HTTPS image URLs and unknown property types', () => {
    const input = plainToInstance(UpdatePropertyDto, {
      imageUrl: 'http://images.example.test/property.jpg',
      type: 'HOSTEL',
    });

    expect(validateSync(input).map((error) => error.property)).toEqual(
      expect.arrayContaining(['imageUrl', 'type']),
    );
  });
});
