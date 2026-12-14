import { Injectable } from '@nestjs/common';
import { JWT } from 'google-auth-library';

const SHEETS_READONLY_SCOPE =
  'https://www.googleapis.com/auth/spreadsheets.readonly';

interface GoogleSheetMetadata {
  properties?: {
    locale?: string;
  };
  sheets?: Array<{
    properties?: {
      sheetId?: number;
      title?: string;
    };
  }>;
}

interface GoogleSheetValues {
  values?: unknown[][];
}

export interface GoogleSheetReadResult {
  rows: unknown[][];
  locale: string;
}

@Injectable()
export class GoogleSheetsService {
  private readonly auth: JWT | null;

  constructor() {
    const email = process.env.GOOGLE_SERVICE_ACCOUNT_EMAIL;
    const privateKey = process.env.GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY;
    this.auth =
      email && privateKey
        ? new JWT({
            email,
            key: privateKey.replace(/\\n/g, '\n'),
            scopes: [SHEETS_READONLY_SCOPE],
          })
        : null;
  }

  isConfigured(): boolean {
    return this.auth !== null;
  }

  async readRows(sheetUrl: string): Promise<GoogleSheetReadResult> {
    let spreadsheetUrl: URL;
    try {
      spreadsheetUrl = new URL(sheetUrl);
    } catch {
      throw new Error('invalid Google Sheet URL');
    }
    const match =
      spreadsheetUrl.hostname === 'docs.google.com'
        ? /^\/spreadsheets\/d\/([^/]+)/.exec(spreadsheetUrl.pathname)
        : null;
    if (!match) {
      throw new Error('invalid Google Sheet URL');
    }
    if (!this.auth) {
      throw new Error(
        'Google Sheets polling requires GOOGLE_SERVICE_ACCOUNT_EMAIL and GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY',
      );
    }

    const spreadsheetId = match[1];
    let metadataResponse: { data: GoogleSheetMetadata };
    try {
      metadataResponse = await this.auth.request<GoogleSheetMetadata>({
        url: `https://sheets.googleapis.com/v4/spreadsheets/${encodeURIComponent(spreadsheetId)}?fields=properties(locale),sheets.properties(sheetId,title)`,
        method: 'GET',
        timeout: 30_000,
      });
    } catch (error) {
      throw new Error(googleSheetsFailureReason(error), { cause: error });
    }
    const sheets = metadataResponse.data.sheets ?? [];
    const gid = new URLSearchParams(
      spreadsheetUrl.hash.replace(/^#/, ''),
    ).get('gid');
    const selectedSheet = gid
      ? sheets.find((sheet) => String(sheet.properties?.sheetId) === gid)
      : (sheets.find(
          (sheet) => sheet.properties?.title === 'Form Responses 1',
        ) ?? sheets[0]);
    const title = selectedSheet?.properties?.title;
    if (!title) {
      throw new Error(
        'worksheet not found: select the Form Responses 1 tab or include its gid in the sheet URL',
      );
    }

    const range = `'${title.replace(/'/g, "''")}'!A:Z`;
    const valuesUrl = new URL(
      `https://sheets.googleapis.com/v4/spreadsheets/${encodeURIComponent(spreadsheetId)}/values/${encodeURIComponent(range)}`,
    );
    valuesUrl.searchParams.set('majorDimension', 'ROWS');
    valuesUrl.searchParams.set('valueRenderOption', 'UNFORMATTED_VALUE');
    let valuesResponse: { data: GoogleSheetValues };
    try {
      valuesResponse = await this.auth.request<GoogleSheetValues>({
        url: valuesUrl.toString(),
        method: 'GET',
        timeout: 30_000,
      });
    } catch (error) {
      throw new Error(googleSheetsFailureReason(error), { cause: error });
    }
    return {
      rows: valuesResponse.data.values ?? [],
      locale: metadataResponse.data.properties?.locale ?? 'en_US',
    };
  }
}

export function googleSheetsFailureReason(error: unknown): string {
  const record = asRecord(error);
  const response = asRecord(record.response);
  const responseData = asRecord(response.data);
  const providerError = asRecord(responseData.error);
  const status = Number(response.status ?? record.status);
  const code = String(record.code ?? '');
  const message = [
    providerError.status,
    providerError.message,
    record.message,
  ]
    .filter((value): value is string => typeof value === 'string')
    .join(' ')
    .toLowerCase();

  if (
    message.includes('requires google_service_account_email') ||
    message.includes('requires the service-account environment variables')
  ) {
    return 'Google Sheets sync is disabled: configure GOOGLE_SERVICE_ACCOUNT_EMAIL and GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY';
  }
  if (
    status === 404 ||
    message.includes('requested entity was not found') ||
    message.includes('spreadsheet not found')
  ) {
    return 'spreadsheet not found: verify the sheet URL and share it with the service account';
  }
  if (
    message.includes('service_disabled') ||
    message.includes('has not been used') ||
    message.includes('api has not been enabled')
  ) {
    return 'Google Sheets API is disabled for the service-account project';
  }
  if (status === 403 || message.includes('permission_denied')) {
    return 'permission denied: share the sheet with the configured service-account email as a viewer';
  }
  if (
    /invalid_grant|private key|pem|decoder routines|invalid jwt|bad key|err_ossl|unsupported/i.test(
      `${code} ${message}`,
    )
  ) {
    return 'bad service-account key: verify GOOGLE_SERVICE_ACCOUNT_EMAIL and GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY';
  }
  if (status === 401 || message.includes('unauthenticated')) {
    return 'service-account authentication failed: verify the email and private key';
  }
  if (message.includes('invalid google sheet url')) {
    return 'invalid Google Sheet URL';
  }
  return 'Google Sheets request failed: verify credentials, API access, sheet sharing, and network connectivity';
}

function asRecord(value: unknown): Record<string, unknown> {
  return value !== null && typeof value === 'object'
    ? (value as Record<string, unknown>)
    : {};
}
