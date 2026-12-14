ALTER TABLE "Property"
    ADD COLUMN "isPublished" BOOLEAN NOT NULL DEFAULT false;

CREATE INDEX "Property_isActive_isPublished_name_idx"
    ON "Property"("isActive", "isPublished", "name");
