import { WhatsAppCloudClient } from "./whatsapp-cloud.client";
import { WHATSAPP_TEMPLATES } from "../domain/whatsapp-templates";

describe("WhatsAppCloudClient", () => {
  const settings = {
    wabaId: "123456",
    phoneNumberId: "789012",
    apiVersion: "v21.0",
    accessToken: "private-token-value",
  };
  const client = new WhatsAppCloudClient();

  afterEach(() => {
    jest.restoreAllMocks();
  });

  it("verifies the phone number over the official Graph API without token in URL", async () => {
    const fetch = jest.spyOn(globalThis, "fetch").mockResolvedValue({
      ok: true,
      status: 200,
      json: async () => ({
        display_phone_number: "+1 555 0100",
        verified_name: "Oak Tree Homes",
      }),
    } as Response);

    await expect(client.getPhoneNumber(settings)).resolves.toMatchObject({
      verified_name: "Oak Tree Homes",
    });

    const [url, options] = fetch.mock.calls[0];
    expect(url).toBe(
      "https://graph.facebook.com/v21.0/789012?fields=display_phone_number%2Cverified_name%2Cquality_rating%2Ccode_verification_status",
    );
    expect(String(url)).not.toContain(settings.accessToken);
    expect((options?.headers as Record<string, string>).Authorization).toBe(
      `Bearer ${settings.accessToken}`,
    );
  });

  it("sends a template using the official messages endpoint and template spec", async () => {
    const fetch = jest.spyOn(globalThis, "fetch").mockResolvedValue({
      ok: true,
      status: 200,
      json: async () => ({ messages: [{ id: "wamid.test-1" }] }),
    } as Response);

    const result = await client.sendTemplate(
      settings,
      "+919876543210",
      WHATSAPP_TEMPLATES.TENANT_WELCOME,
      ["Tenant", "Property", "Room", "Bed", "14 Dec 2026"],
    );

    expect(result.messageId).toBe("wamid.test-1");
    const [url, options] = fetch.mock.calls[0];
    expect(url).toBe("https://graph.facebook.com/v21.0/789012/messages");
    const body = JSON.parse(String(options?.body));
    expect(body.template.name).toBe("oaktree_tenant_welcome");
    expect(body.to).toBe("919876543210");
  });

  it.each([
    ["190", "invalid or expired", false],
    ["100", "could not find", false],
    ["4", "rate-limited", true],
    ["80007", "rate-limited", true],
    ["131016", "rate-limited", true],
    ["131026", "cannot receive", false],
    ["131047", "customer care window", false],
    ["132000", "parameters do not match", false],
    ["132001", "template is missing", false],
  ] as const)("maps Graph code %s without exposing credentials", async (code, text, retry) => {
    jest.spyOn(globalThis, "fetch").mockResolvedValue({
      ok: false,
      status: 400,
      json: async () => ({
        error: {
          code,
          message: "Graph provider response",
        },
      }),
    } as Response);

    const error = await client
      .getPhoneNumber(settings)
      .then(() => {
        throw new Error("Expected Graph request to fail");
      })
      .catch((failure: unknown) => failure as Error & { temporary: boolean });

    expect(error.message).toContain(text);
    expect(error.message).not.toContain(settings.accessToken);
    expect(error.temporary).toBe(retry);
  });
});
