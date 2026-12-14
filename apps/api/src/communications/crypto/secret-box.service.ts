import { Injectable } from "@nestjs/common";
import { decryptSecret, encryptSecret, parseEncryptionKey } from "./secret-box";

@Injectable()
export class SecretBoxService {
  private key(): Buffer | null {
    return parseEncryptionKey(process.env.COMMUNICATIONS_ENCRYPTION_KEY);
  }

  get keyVersion(): number {
    const version = Number(process.env.COMMUNICATIONS_ENCRYPTION_KEY_VERSION);
    return Number.isInteger(version) && version > 0 ? version : 1;
  }

  isConfigured(): boolean {
    return this.key() !== null;
  }

  encrypt(plaintext: string, aad: string): string {
    const key = this.key();
    if (!key)
      throw new Error("COMMUNICATIONS_ENCRYPTION_KEY is not configured");
    return encryptSecret(plaintext, key, aad);
  }

  decrypt(envelope: string, aad: string): string {
    const key = this.key();
    if (!key)
      throw new Error("COMMUNICATIONS_ENCRYPTION_KEY is not configured");
    return decryptSecret(envelope, key, aad);
  }
}
