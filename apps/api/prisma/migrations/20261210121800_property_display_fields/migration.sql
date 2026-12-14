CREATE TYPE "PropertyType" AS ENUM ('WOMENS_PG', 'MENS_PG', 'FAMILY_PG');

ALTER TABLE "Property"
ADD COLUMN "imageUrl" TEXT,
ADD COLUMN "type" "PropertyType";
