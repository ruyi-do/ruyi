import { createHash } from 'node:crypto';

export const MAX_ATTACHMENT_BYTES = 10 * 1024 * 1024;

export interface AttachmentCapabilities {
  images: boolean;
  pdf: boolean;
}

export interface AttachmentInput {
  kind: 'image' | 'pdf';
  mimeType: string;
  dataBase64: string;
  filename?: string;
}

export interface ValidatedAttachment {
  kind: 'image' | 'pdf';
  mimeType: string;
  sizeBytes: number;
  sha256: string;
  filename?: string;
}

const IMAGE_MIMES = new Set(['image/png', 'image/jpeg', 'image/webp', 'image/gif']);

/**
 * Validate image/PDF attachments and gate them behind verified adapter
 * capabilities (§11 M6: enabled only when adapter/contract verification passes).
 */
export function validateAttachment(
  input: AttachmentInput,
  capabilities: AttachmentCapabilities = { images: false, pdf: false },
): { ok: true; attachment: ValidatedAttachment } | { ok: false; code: string; message: string } {
  if (input.kind === 'image' && !capabilities.images) {
    return { ok: false, code: 'CAPABILITY_DENIED', message: 'image attachments are disabled for the current adapter' };
  }
  if (input.kind === 'pdf' && !capabilities.pdf) {
    return { ok: false, code: 'CAPABILITY_DENIED', message: 'PDF attachments are disabled for the current adapter' };
  }
  if (input.kind === 'image' && !IMAGE_MIMES.has(input.mimeType)) {
    return { ok: false, code: 'INVALID_ATTACHMENT', message: `unsupported image MIME type: ${input.mimeType}` };
  }
  if (input.kind === 'pdf' && input.mimeType !== 'application/pdf') {
    return { ok: false, code: 'INVALID_ATTACHMENT', message: `unsupported PDF MIME type: ${input.mimeType}` };
  }
  const normalized = input.dataBase64.replace(/\s+/g, '');
  if (normalized.length === 0 || normalized.length % 4 !== 0 || !/^[A-Za-z0-9+/]*={0,2}$/.test(normalized)) {
    return { ok: false, code: 'INVALID_ATTACHMENT', message: 'attachment dataBase64 is invalid' };
  }
  const buf = Buffer.from(normalized, 'base64');
  if (buf.length === 0) {
    return { ok: false, code: 'INVALID_ATTACHMENT', message: 'attachment is empty' };
  }
  if (buf.length > MAX_ATTACHMENT_BYTES) {
    return { ok: false, code: 'ATTACHMENT_TOO_LARGE', message: `attachment exceeds ${MAX_ATTACHMENT_BYTES} bytes` };
  }
  return {
    ok: true,
    attachment: {
      kind: input.kind,
      mimeType: input.mimeType,
      sizeBytes: buf.length,
      sha256: createHash('sha256').update(buf).digest('hex'),
      ...(input.filename !== undefined ? { filename: input.filename } : {}),
    },
  };
}
