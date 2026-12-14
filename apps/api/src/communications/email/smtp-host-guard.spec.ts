import {
  SmtpHostRejectedError,
  isPrivateAddress,
  resolvePublicSmtpHost,
} from "./smtp-host-guard";

describe("smtp-host-guard", () => {
  it("classifies private and public addresses", () => {
    for (const a of [
      "127.0.0.1",
      "10.1.2.3",
      "172.16.0.1",
      "172.31.255.255",
      "192.168.1.1",
      "169.254.169.254",
      "0.0.0.0",
      "100.64.0.1",
      "224.0.0.1",
      "::1",
      "::",
      "fc00::1",
      "fd12::1",
      "fe80::1",
      "::ffff:127.0.0.1",
    ]) {
      expect(isPrivateAddress(a)).toBe(true);
    }
    for (const a of ["8.8.8.8", "172.32.0.1", "1.1.1.1", "2607:f8b0:4004::1"]) {
      expect(isPrivateAddress(a)).toBe(false);
    }
  });

  it("rejects IP literals that are private", async () => {
    await expect(resolvePublicSmtpHost("169.254.169.254")).rejects.toThrow(
      SmtpHostRejectedError,
    );
  });

  it("rejects names that resolve to any private address", async () => {
    const lookup = async () => [
      { address: "8.8.8.8", family: 4 },
      { address: "10.0.0.5", family: 4 },
    ];
    await expect(
      resolvePublicSmtpHost("mail.example.com", { lookup }),
    ).rejects.toThrow(SmtpHostRejectedError);
  });

  it("rejects unresolvable names", async () => {
    const lookup = async () => {
      throw new Error("ENOTFOUND");
    };
    await expect(
      resolvePublicSmtpHost("nope.invalid", { lookup }),
    ).rejects.toThrow(SmtpHostRejectedError);
  });

  it("returns the vetted public address", async () => {
    const lookup = async () => [{ address: "203.0.113.9", family: 4 }];
    const result = await resolvePublicSmtpHost("smtp.example.com", { lookup });
    expect(result.address).toBe("203.0.113.9");
  });

  it("allows private hosts only when explicitly enabled", async () => {
    const result = await resolvePublicSmtpHost("127.0.0.1", {
      allowPrivate: true,
    });
    expect(result.address).toBe("127.0.0.1");
  });
});
