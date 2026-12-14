'use strict';

const { spawn } = require('node:child_process');
const { createWriteStream } = require('node:fs');
const { mkdir, rm } = require('node:fs/promises');
const { join } = require('node:path');
const { pipeline } = require('node:stream/promises');

async function main() {
  const backupDirectory = join(process.cwd(), 'backups');
  await mkdir(backupDirectory, { recursive: true });
  const timestamp = new Date().toISOString().replace(/[:.]/g, '-');
  const backupPath = join(backupDirectory, `hostel-${timestamp}.dump`);
  const dump = spawn(
    'docker',
    [
      'compose',
      'exec',
      '-T',
      'postgres',
      'sh',
      '-c',
      'exec pg_dump --format=custom --no-owner --no-acl --username "$POSTGRES_USER" "$POSTGRES_DB"',
    ],
    { stdio: ['ignore', 'pipe', 'inherit'] },
  );
  const output = createWriteStream(backupPath, { flags: 'wx' });
  const exit = new Promise((resolve, reject) => {
    dump.once('error', reject);
    dump.once('close', (code) => {
      if (code === 0) resolve();
      else reject(new Error(`pg_dump exited with status ${code}`));
    });
  });

  try {
    await Promise.all([pipeline(dump.stdout, output), exit]);
    console.log(`PostgreSQL backup written to ${backupPath}`);
  } catch (error) {
    await rm(backupPath, { force: true });
    throw error;
  }
}

main().catch((error) => {
  console.error(`PostgreSQL backup failed: ${error.message}`);
  process.exitCode = 1;
});
