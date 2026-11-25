import crypto from 'node:crypto';
import fs from 'node:fs';
import { config } from './config.js';

function ossConfigured() {
  const o = config.oss;
  return Boolean(o.accessKeyId && o.accessKeySecret && o.bucket && o.endpoint);
}

function endpointHost() {
  return config.oss.endpoint
    .replace(/^https?:\/\//, '')
    .replace(/\/+$/, '');
}

function encodeKey(key) {
  return String(key)
    .replace(/^\/+/, '')
    .split('/')
    .map((part) => encodeURIComponent(part))
    .join('/');
}

export function ossStatus() {
  return {
    configured: ossConfigured(),
    storageMode: config.storageMode,
    bucket: config.oss.bucket || null,
    region: config.oss.region || null,
    note: ossConfigured()
      ? 'OSS 已配置：客户端可获取短期签名地址，媒体流量不经过应用服务器。'
      : 'OSS 未配置：使用本机媒体目录与带签名的 Range 流。',
  };
}

/** Alibaba Cloud OSS V1 signed GET URL (works with bucket ACL private). */
export function signedGetUrl(objectKey, ttlSec = 3600) {
  if (!ossConfigured()) return null;
  const expires = Math.floor(Date.now() / 1000) + ttlSec;
  const canonicalResource = `/${config.oss.bucket}/${objectKey.replace(/^\/+/, '')}`;
  const stringToSign = `GET\n\n\n${expires}\n${canonicalResource}`;
  const signature = crypto
    .createHmac('sha1', config.oss.accessKeySecret)
    .update(stringToSign)
    .digest('base64');
  const host = `${config.oss.bucket}.${endpointHost()}`;
  return `https://${host}/${encodeKey(objectKey)}?OSSAccessKeyId=${encodeURIComponent(
    config.oss.accessKeyId,
  )}&Expires=${expires}&Signature=${encodeURIComponent(signature)}`;
}

export function publicObjectUrl(objectKey) {
  if (!ossConfigured()) return null;
  if (config.oss.publicBase) return `${config.oss.publicBase}/${encodeKey(objectKey)}`;
  return `https://${config.oss.bucket}.${endpointHost()}/${encodeKey(objectKey)}`;
}

/** Server-side PUT for admin uploads when STORAGE_MODE=oss. */
export async function putObject(objectKey, filePath, contentType = 'application/octet-stream') {
  if (!ossConfigured()) throw new Error('OSS is not configured');
  const date = new Date().toUTCString();
  const contentMd5 = crypto.createHash('md5').update(fs.readFileSync(filePath)).digest('base64');
  const canonicalResource = `/${config.oss.bucket}/${objectKey.replace(/^\/+/, '')}`;
  const stringToSign = `PUT\n${contentMd5}\n${contentType}\n${date}\n${canonicalResource}`;
  const signature = crypto
    .createHmac('sha1', config.oss.accessKeySecret)
    .update(stringToSign)
    .digest('base64');
  const host = `${config.oss.bucket}.${endpointHost()}`;
  const body = fs.createReadStream(filePath);
  const response = await fetch(`https://${host}/${encodeKey(objectKey)}`, {
    method: 'PUT',
    headers: {
      Date: date,
      'Content-Type': contentType,
      'Content-MD5': contentMd5,
      Authorization: `OSS ${config.oss.accessKeyId}:${signature}`,
    },
    body,
    duplex: 'half',
  });
  if (!response.ok) {
    const text = await response.text().catch(() => '');
    throw new Error(`OSS upload failed: ${response.status} ${text.slice(0, 200)}`);
  }
  return { key: objectKey, url: publicObjectUrl(objectKey) };
}
