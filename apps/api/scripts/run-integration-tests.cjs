'use strict';

const { spawnSync } = require('node:child_process');

const databaseUrl = process.env.TEST_DATABASE_URL;
if (!databaseUrl) {
  console.error('Set TEST_DATABASE_URL to a dedicated PostgreSQL test database.');
  process.exit(1);
}

let databaseName;
try {
  const parsedUrl = new URL(databaseUrl);
  if (!['postgres:', 'postgresql:'].includes(parsedUrl.protocol)) {
    throw new Error('Unsupported database protocol');
  }
  databaseName = decodeURIComponent(parsedUrl.pathname.replace(/^\/+/, ''));
} catch {
  console.error('TEST_DATABASE_URL must be a valid PostgreSQL connection URL.');
  process.exit(1);
}

if (!/(^|[_-])test($|[_-])/i.test(databaseName)) {
  console.error('The TEST_DATABASE_URL database name must contain "test".');
  process.exit(1);
}

const jestPath = require.resolve('jest/bin/jest');
const result = spawnSync(
  process.execPath,
  [
    jestPath,
    '--runInBand',
    '--runTestsByPath',
    'src/tenant/tenant-prisma.integration.spec.ts',
    'src/allocation/allocation-concurrency.integration.spec.ts',
    'src/billing/database-invariants.integration.spec.ts',
    'src/audit-events/audit-events.integration.spec.ts',
    'src/support-tickets/support-tickets.integration.spec.ts',
    'src/inventory/property-lifecycle.integration.spec.ts',
  ],
  {
    stdio: 'inherit',
    env: { ...process.env, DATABASE_URL: databaseUrl },
  },
);

if (result.error) {
  console.error(result.error.message);
  process.exit(1);
}
process.exit(result.status === null ? 1 : result.status);
