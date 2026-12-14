CREATE TYPE "LinkType" AS ENUM ('FORM', 'SHEET', 'DOCUMENT', 'URL');

CREATE TABLE "LinkCategory" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "LinkCategory_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "Link" (
    "id" TEXT NOT NULL,
    "organizationId" TEXT NOT NULL,
    "propertyId" TEXT,
    "categoryId" TEXT,
    "title" TEXT NOT NULL,
    "type" "LinkType" NOT NULL,
    "url" TEXT NOT NULL,
    "description" TEXT,
    "isFavourite" BOOLEAN NOT NULL DEFAULT false,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Link_pkey" PRIMARY KEY ("id")
);

CREATE INDEX "LinkCategory_organizationId_idx"
    ON "LinkCategory"("organizationId");
CREATE UNIQUE INDEX "LinkCategory_organizationId_name_key"
    ON "LinkCategory"("organizationId", "name");
CREATE UNIQUE INDEX "LinkCategory_id_organizationId_key"
    ON "LinkCategory"("id", "organizationId");
CREATE INDEX "Link_organizationId_propertyId_createdAt_idx"
    ON "Link"("organizationId", "propertyId", "createdAt");
CREATE INDEX "Link_organizationId_type_createdAt_idx"
    ON "Link"("organizationId", "type", "createdAt");
CREATE INDEX "Link_organizationId_categoryId_idx"
    ON "Link"("organizationId", "categoryId");
CREATE INDEX "Link_organizationId_isFavourite_createdAt_idx"
    ON "Link"("organizationId", "isFavourite", "createdAt");

ALTER TABLE "LinkCategory"
    ADD CONSTRAINT "LinkCategory_organizationId_fkey"
    FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
    ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "Link"
    ADD CONSTRAINT "Link_organizationId_fkey"
    FOREIGN KEY ("organizationId") REFERENCES "Organization"("id")
    ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "Link"
    ADD CONSTRAINT "Link_propertyId_organizationId_fkey"
    FOREIGN KEY ("propertyId", "organizationId")
    REFERENCES "Property"("id", "organizationId")
    ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "Link"
    ADD CONSTRAINT "Link_categoryId_organizationId_fkey"
    FOREIGN KEY ("categoryId", "organizationId")
    REFERENCES "LinkCategory"("id", "organizationId")
    ON DELETE RESTRICT ON UPDATE CASCADE;
