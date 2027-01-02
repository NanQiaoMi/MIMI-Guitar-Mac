import { deflateSync, inflateSync } from 'node:zlib';
import {
  MAX_IBE_DECOMPRESSED_BYTES,
  OUR_KEY,
  OUR_MAGIC,
  decodeOriginalIbeToJson,
  isOurFormat,
  xorBytes,
} from './ibe.ts';
import { decodeMimiPayload, validateDecodedScore } from './ibe.payload.ts';

export { MAX_IBE_DECOMPRESSED_BYTES };

/** Node 端受限 inflate：通过 maxOutputLength 防止解压炸弹耗尽内存 */
export function inflateWithLimitNode(
  bytes: Uint8Array,
  maxBytes = MAX_IBE_DECOMPRESSED_BYTES,
): Buffer {
  try {
    const inflated = inflateSync(bytes, { maxOutputLength: maxBytes });
    if (inflated.byteLength > maxBytes) {
      throw new Error(`IBE 解压结果超过安全上限 (${maxBytes} 字节)`);
    }
    return inflated;
  } catch (error) {
    const code = (error as { code?: unknown } | null)?.code;
    if (
      code === 'ERR_BUFFER_TOO_LARGE' ||
      (error instanceof RangeError && /maxOutputLength|length/i.test(error.message))
    ) {
      throw new Error(`IBE 解压结果超过安全上限 (${maxBytes} 字节)`, { cause: error });
    }
    throw error;
  }
}

/** Node 端完整解码：同时支持原站 AR 格式与自有 MIMI 格式 */
export function decodeIbeToJsonNode(
  ibe: Uint8Array,
  maxDecompressedBytes = MAX_IBE_DECOMPRESSED_BYTES,
): Record<string, unknown> {
  if (isOurFormat(ibe)) {
    const body = xorBytes(ibe.subarray(4), OUR_KEY);
    const inflated = inflateWithLimitNode(
      new Uint8Array(body.buffer, body.byteOffset, body.length),
      maxDecompressedBytes,
    );
    const payload = JSON.parse(new TextDecoder().decode(inflated)) as Record<string, unknown>;
    return decodeMimiPayload(payload);
  }
  return validateDecodedScore(decodeOriginalIbeToJson(ibe, maxDecompressedBytes), '原站 IBE 乐谱');
}

/** Node 端自有格式编码：归一化 JSON → MIMI 魔数 + deflate + XOR */
export function encodeJsonToIbeNode(scoreObj: Record<string, unknown>): Uint8Array {
  const json = JSON.stringify(scoreObj);
  const deflated = deflateSync(new TextEncoder().encode(json));
  const xored = xorBytes(new Uint8Array(deflated), OUR_KEY);
  const magic = new TextEncoder().encode(OUR_MAGIC);
  const out = new Uint8Array(magic.length + xored.length);
  out.set(magic, 0);
  out.set(new Uint8Array(xored.buffer, xored.byteOffset, xored.length), magic.length);
  return out;
}
