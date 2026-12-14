import "reflect-metadata";
import { plainToInstance } from "class-transformer";
import { validateSync } from "class-validator";
import { BillingListQueryDto } from "./dto/billing-list.dto";
import { ReportQueryDto } from "../reports/dto/reports.dto";

describe("billing and report query contracts", () => {
  it("accepts an invoice property filter but rejects unknown query parameters", () => {
    const query = plainToInstance(BillingListQueryDto, {
      propertyId: "property-a",
      unexpected: "value",
    });

    const errors = validateSync(query, {
      whitelist: true,
      forbidNonWhitelisted: true,
    });

    expect(errors.map((error) => error.property)).toEqual(["unexpected"]);
  });

  it("rejects page and limit on aggregate reports", () => {
    const query = plainToInstance(ReportQueryDto, {
      propertyId: "property-a",
      page: "1",
      limit: "20",
    });

    const errors = validateSync(query, {
      whitelist: true,
      forbidNonWhitelisted: true,
    });

    expect(errors.map((error) => error.property)).toEqual(
      expect.arrayContaining(["page", "limit"]),
    );
  });
});
