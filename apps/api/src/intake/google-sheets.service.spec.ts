import 'reflect-metadata';

const mockRequest = jest.fn();

jest.mock('google-auth-library', () => ({
  JWT: jest.fn().mockImplementation(() => ({ request: mockRequest })),
}));

import { JWT } from 'google-auth-library';
import {
  GoogleSheetsService,
  googleSheetsFailureReason,
} from './google-sheets.service';

describe('GoogleSheetsService', () => {
  const originalEmail = process.env.GOOGLE_SERVICE_ACCOUNT_EMAIL;
  const originalKey = process.env.GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY;

  afterEach(() => {
    mockRequest.mockReset();
    if (originalEmail === undefined) {
      delete process.env.GOOGLE_SERVICE_ACCOUNT_EMAIL;
    } else {
      process.env.GOOGLE_SERVICE_ACCOUNT_EMAIL = originalEmail;
    }
    if (originalKey === undefined) {
      delete process.env.GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY;
    } else {
      process.env.GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY = originalKey;
    }
  });

  it('restores escaped key newlines and reads the Form Responses 1 tab as unformatted values', async () => {
    process.env.GOOGLE_SERVICE_ACCOUNT_EMAIL = 'sheets@example.test';
    process.env.GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY =
      '-----BEGIN PRIVATE KEY-----\\nkey-data\\n-----END PRIVATE KEY-----\\n';
    mockRequest
      .mockResolvedValueOnce({
        data: {
          properties: { locale: 'en_GB' },
          sheets: [
            { properties: { sheetId: 0, title: 'Sheet1' } },
            { properties: { sheetId: 42, title: 'Form Responses 1' } },
          ],
        },
      })
      .mockResolvedValueOnce({ data: { values: [['Timestamp']] } });

    const service = new GoogleSheetsService();
    const result = await service.readRows(
      'https://docs.google.com/spreadsheets/d/sheet-id/edit',
    );

    expect(JWT).toHaveBeenCalledWith(
      expect.objectContaining({
        email: 'sheets@example.test',
        key: '-----BEGIN PRIVATE KEY-----\nkey-data\n-----END PRIVATE KEY-----\n',
        scopes: ['https://www.googleapis.com/auth/spreadsheets.readonly'],
      }),
    );
    expect(result).toEqual({ rows: [['Timestamp']], locale: 'en_GB' });
    const valuesRequest = mockRequest.mock.calls[1][0];
    expect(valuesRequest.url).toContain('Form%20Responses%201');
    expect(valuesRequest.url).toContain('valueRenderOption=UNFORMATTED_VALUE');
    expect(valuesRequest.timeout).toBe(30_000);
  });

  it.each([
    [
      { response: { status: 404 } },
      'spreadsheet not found',
    ],
    [
      {
        response: {
          status: 403,
          data: { error: { status: 'SERVICE_DISABLED' } },
        },
      },
      'Google Sheets API is disabled',
    ],
    [
      { response: { status: 403, data: { error: { status: 'PERMISSION_DENIED' } } } },
      'permission denied',
    ],
    [{ code: 'ERR_OSSL_UNSUPPORTED' }, 'bad service-account key'],
  ])('classifies Google API errors without exposing provider payloads', (error, expected) => {
    expect(googleSheetsFailureReason(error)).toContain(expected);
  });
});
