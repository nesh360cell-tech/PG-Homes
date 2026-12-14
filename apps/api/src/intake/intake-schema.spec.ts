import { readFileSync } from "node:fs";
import { resolve } from "node:path";

describe("Google Form intake schema", () => {
  it("keeps new intake and allocation columns nullable without backfill", () => {
    const schema = readFileSync(
      resolve(__dirname, "../../prisma/schema.prisma"),
      "utf8",
    );
    const migration = readFileSync(
      resolve(
        __dirname,
        "../../prisma/migrations/20261214110900_google_form_intake_update/migration.sql",
      ),
      "utf8",
    );

    expect(schema).toMatch(/expectedMoveOutDate\s+DateTime\?/);
    expect(schema).toMatch(/governmentIdDocumentUrl\s+String\?/);
    expect(migration).toContain(
      'ADD COLUMN "expectedMoveOutDate" TIMESTAMP(3)',
    );
    expect(migration).toContain('ADD COLUMN "governmentIdDocumentUrl" TEXT');
    expect(migration).not.toMatch(
      /UPDATE\s+"(IntakeRequest|Allocation)"\s+SET/i,
    );
  });
});
