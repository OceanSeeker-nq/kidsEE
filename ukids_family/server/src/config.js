import path from 'node:path';
import { fileURLToPath } from 'node:url';
import fs from 'node:fs';
import crypto from 'node:crypto';
import 'dotenv/config';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
export const SERVER_ROOT = path.resolve(__dirname, '..');
export const PROJECT_ROOT = path.resolve(SERVER_ROOT, '..');
export const DATA_DIR = process.env.DATA_DIR
  ? path.resolve(process.env.DATA_DIR)
  : path.join(SERVER_ROOT, 'data');
export const MEDIA_DIR = path.join(DATA_DIR, 'media');
export const UPLOAD_DIR = path.join(MEDIA_DIR, 'uploads');
export const DB_PATH = process.env.DB_PATH
  ? path.resolve(process.env.DB_PATH)
  : path.join(DATA_DIR, 'sprout.db');
export const CLIENT_BUILD_DIR = path.join(PROJECT_ROOT, 'client', 'build', 'web');

for (const dir of [DATA_DIR, MEDIA_DIR, UPLOAD_DIR]) {
  fs.mkdirSync(dir, { recursive: true });
}

function secretFromEnvOrFile() {
  if (process.env.APP_SECRET) return process.env.APP_SECRET;
  const file = path.join(DATA_DIR, '.app-secret');
  if (fs.existsSync(file)) return fs.readFileSync(file, 'utf8').trim();
  const secret = crypto.randomBytes(48).toString('base64url');
  fs.writeFileSync(file, secret, { mode: 0o600 });
  return secret;
}

export const config = {
  port: Number(process.env.PORT || 3000),
  host: process.env.HOST || '0.0.0.0',
  appName: process.env.APP_NAME || '小芽成长',
  appNameEn: process.env.APP_NAME_EN || 'Sprout Family',
  secret: secretFromEnvOrFile(),
  timezone: process.env.APP_TIMEZONE || 'Asia/Shanghai',
  dayCutoffHour: Number(process.env.DAY_CUTOFF_HOUR || 4),
  adminUsername: process.env.ADMIN_USERNAME || 'parent',
  adminPassword: process.env.ADMIN_PASSWORD || 'family123',
  familyPin: process.env.FAMILY_PIN || '1234',
  demoProfiles: (process.env.DEMO_PROFILES || 'on').toLowerCase() !== 'off',
  storageMode: (process.env.STORAGE_MODE || 'local').toLowerCase(),
  publicBaseUrl: (process.env.PUBLIC_BASE_URL || '').replace(/\/$/, ''),
  corsOrigin: process.env.CORS_ORIGIN || '*',
  oss: {
    region: process.env.OSS_REGION || '',
    bucket: process.env.OSS_BUCKET || '',
    accessKeyId: process.env.OSS_ACCESS_KEY_ID || '',
    accessKeySecret: process.env.OSS_ACCESS_KEY_SECRET || '',
    endpoint: process.env.OSS_ENDPOINT || '',
    publicBase: (process.env.OSS_PUBLIC_BASE || '').replace(/\/$/, ''),
  },
};

export const mediaRoots = [MEDIA_DIR];
