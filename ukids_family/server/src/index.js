import express from 'express';
import cors from 'cors';
import fs from 'node:fs';
import path from 'node:path';
import { config, CLIENT_BUILD_DIR, MEDIA_DIR, UPLOAD_DIR } from './config.js';
import { initializeDatabase } from './db.js';
import { router } from './routes.js';
import { ossStatus } from './oss.js';
import { startAutoBackup, stopAutoBackup } from './backup.js';
import { nowIso } from './time.js';

initializeDatabase();

const app = express();
app.disable('x-powered-by');
app.set('trust proxy', true);
app.use(
  cors({
    origin: config.corsOrigin === '*' ? true : config.corsOrigin.split(',').map((s) => s.trim()),
    credentials: false,
    exposedHeaders: ['Content-Range', 'Accept-Ranges', 'Content-Length'],
  }),
);
app.use(express.json({ limit: '2mb' }));
app.use(express.urlencoded({ extended: false, limit: '2mb' }));

app.use((req, res, next) => {
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('Referrer-Policy', 'no-referrer');
  const started = Date.now();
  res.on('finish', () => {
    if (req.path.startsWith('/api/media/')) return;
    const ms = Date.now() - started;
    if (process.env.LOG_REQUESTS !== '0') {
      console.log(`${nowIso()} ${req.method} ${req.originalUrl.split('?')[0]} ${res.statusCode} ${ms}ms`);
    }
  });
  next();
});

app.use('/api', router);

const staticOptions = { maxAge: '7d', fallthrough: true, index: false };
for (const dir of ['covers', 'audio-covers']) {
  app.use(`/media/${dir}`, express.static(path.join(MEDIA_DIR, dir), staticOptions));
}
app.use('/media/uploads/images', express.static(path.join(UPLOAD_DIR, 'images'), staticOptions));
app.use(
  '/media/uploads/subtitles',
  express.static(path.join(UPLOAD_DIR, 'subtitles'), {
    ...staticOptions,
    setHeaders(res, filePath) {
      if (filePath.toLowerCase().endsWith('.vtt')) res.setHeader('Content-Type', 'text/vtt; charset=utf-8');
      if (filePath.toLowerCase().endsWith('.srt')) res.setHeader('Content-Type', 'application/x-subrip; charset=utf-8');
    },
  }),
);

app.get('/health', (req, res) => {
  res.json({
    ok: true,
    app: config.appName,
    version: '1.0.0',
    time: nowIso(),
    storage: config.storageMode,
    ossConfigured: ossStatus().configured,
  });
});

const clientIndex = path.join(CLIENT_BUILD_DIR, 'index.html');
if (fs.existsSync(CLIENT_BUILD_DIR)) {
  app.use(express.static(CLIENT_BUILD_DIR, { maxAge: '1h', index: false }));
}
app.use((req, res, next) => {
  if (req.method !== 'GET' || req.path.startsWith('/api/') || req.path.startsWith('/media/')) return next();
  if (fs.existsSync(clientIndex)) return res.sendFile(clientIndex);
  return res
    .status(503)
    .type('html')
    .send(
      `<!doctype html><html lang="zh-CN"><meta charset="utf-8"><title>${config.appName}</title>` +
        `<body style="font-family:system-ui;padding:48px;line-height:1.7;background:#f7f4ec;color:#24352b">` +
        `<h1>${config.appName} 后端已启动</h1>` +
        `<p>还没有找到 Flutter Web 构建产物。请先在 <code>client</code> 目录执行 <code>flutter build web</code>。</p>` +
        `<p>API 健康检查：<a href="/health">/health</a></p></body></html>`,
    );
});

app.use('/api', (req, res) => {
  res.status(404).json({ error: 'NOT_FOUND', message: '接口不存在' });
});

app.use((error, req, res, next) => {
  if (res.headersSent) return next(error);
  if (error?.code === 'LIMIT_FILE_SIZE') {
    return res.status(413).json({ error: 'FILE_TOO_LARGE', message: '文件太大，单个文件最大 4GB' });
  }
  if (
    error?.message === '只支持视频或音频文件' ||
    error?.message === '只支持图片文件' ||
    error?.message === '只支持 VTT 或 SRT 字幕文件'
  ) {
    return res.status(415).json({ error: 'UNSUPPORTED_MEDIA', message: error.message });
  }
  if (error instanceof SyntaxError && 'body' in error) {
    return res.status(400).json({ error: 'BAD_JSON', message: '请求体不是合法 JSON' });
  }
  console.error('[server error]', error);
  res.status(500).json({ error: 'INTERNAL_ERROR', message: '服务器出了点小问题' });
});

app.listen(config.port, config.host, () => {
  console.log(`${config.appName} server listening on http://${config.host}:${config.port}`);
  console.log(`Storage: ${config.storageMode}${ossStatus().configured ? ' + Alibaba Cloud OSS' : ''}`);
  console.log(`Client build: ${fs.existsSync(clientIndex) ? CLIENT_BUILD_DIR : 'not built yet'}`);
  // 阶段 5 · D7：数据库自动备份（启动即一次 + 定时）
  startAutoBackup();
});

// 进程退出前停掉备份定时器，避免测试/重启时残留
for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, () => {
    stopAutoBackup();
    process.exit(0);
  });
}
