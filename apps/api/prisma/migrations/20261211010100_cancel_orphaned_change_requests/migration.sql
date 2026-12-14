UPDATE "ChangeRequest" AS request
SET
    "status" = 'CANCELLED',
    "reviewedAt" = COALESCE(request."reviewedAt", CURRENT_TIMESTAMP),
    "rejectionReason" = COALESCE(
        request."rejectionReason",
        CASE
            WHEN request."propertyId" IS NULL
                THEN 'Property was deleted before this request could be reviewed'
            ELSE 'The requested inventory record no longer exists'
        END
    ),
    "updatedAt" = CURRENT_TIMESTAMP
WHERE request."status" = 'PENDING'
  AND (
      request."propertyId" IS NULL
      OR (
          request."entityType" = 'PROPERTY'
          AND NOT EXISTS (
              SELECT 1
              FROM "Property" property
              WHERE property."id" = request."entityId"
                AND property."organizationId" = request."organizationId"
          )
      )
      OR (
          request."entityType" = 'BUILDING'
          AND NOT EXISTS (
              SELECT 1
              FROM "Building" building
              WHERE building."id" = request."entityId"
                AND building."organizationId" = request."organizationId"
                AND building."propertyId" = request."propertyId"
          )
      )
      OR (
          request."entityType" = 'FLOOR'
          AND NOT EXISTS (
              SELECT 1
              FROM "Floor" floor
              JOIN "Building" building ON building."id" = floor."buildingId"
              WHERE floor."id" = request."entityId"
                AND floor."organizationId" = request."organizationId"
                AND building."organizationId" = request."organizationId"
                AND building."propertyId" = request."propertyId"
          )
      )
      OR (
          request."entityType" = 'ROOM'
          AND NOT EXISTS (
              SELECT 1
              FROM "Room" room
              JOIN "Floor" floor ON floor."id" = room."floorId"
              JOIN "Building" building ON building."id" = floor."buildingId"
              WHERE room."id" = request."entityId"
                AND room."organizationId" = request."organizationId"
                AND floor."organizationId" = request."organizationId"
                AND building."organizationId" = request."organizationId"
                AND building."propertyId" = request."propertyId"
          )
      )
      OR (
          request."entityType" = 'BED'
          AND NOT EXISTS (
              SELECT 1
              FROM "Bed" bed
              JOIN "Room" room ON room."id" = bed."roomId"
              JOIN "Floor" floor ON floor."id" = room."floorId"
              JOIN "Building" building ON building."id" = floor."buildingId"
              WHERE bed."id" = request."entityId"
                AND bed."organizationId" = request."organizationId"
                AND room."organizationId" = request."organizationId"
                AND floor."organizationId" = request."organizationId"
                AND building."organizationId" = request."organizationId"
                AND building."propertyId" = request."propertyId"
          )
      )
  );
