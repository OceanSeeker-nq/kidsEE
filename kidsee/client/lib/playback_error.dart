/// 播放失败的分类与建议（阶段 2.4）。
///
/// 原来的问题：播放失败只显示「媒体加载失败：PlatformException(...)」，
/// 家长看不懂，也不知道该做什么。
///
/// 现在把常见失败分成几类，每类给一句人话 + 一个可操作的动作：
///
/// | 类型 | 典型原因 | 建议 |
/// | --- | --- | --- |
/// | network | 断网 / 服务端没开 | 检查网络，或确认服务地址 |
/// | notFound | 文件被删 / 路径变了 | 让家长重新上传 |
/// | format | 编码不支持 | 换成 mp4/h264 |
/// | auth | 令牌过期 / 额度 | 重新登录 / 让家长加时 |
/// | unknown | 其他 | 重试 + 反馈 |
enum PlaybackErrorKind {
  network,
  notFound,
  format,
  auth,
  quota,
  concurrency,
  unknown,
}

class PlaybackError {
  const PlaybackError({
    required this.kind,
    required this.title,
    required this.message,
    this.action,
    this.retryable = true,
  });

  final PlaybackErrorKind kind;
  final String title;
  final String message;

  /// 给用户的可操作建议（按钮文案）
  final String? action;
  final bool retryable;

  /// 从任意异常推断分类。
  static PlaybackError from(Object error) {
    // 注意：Exception('xxx').toString() 是 'Exception: xxx'，
    // 所以抓关键词时要兼容前缀。统一转小写后做 contains。
    final text = error.toString().toLowerCase();

    // 网络类
    if (text.contains('socket') ||
        text.contains('host lookup') ||
        text.contains('connection refused') ||
        text.contains('network') ||
        text.contains('timeout') ||
        text.contains('timed out') ||
        text.contains('clientexception') ||
        text.contains('failed to connect')) {
      return const PlaybackError(
        kind: PlaybackErrorKind.network,
        title: '连不上服务器',
        message: '检查一下网络，或者确认家庭服务器还开着。',
        action: '重试',
      );
    }

    // 资源不存在
    if (text.contains('404') ||
        text.contains('not found') ||
        text.contains('找不到') ||
        text.contains('没有找到') ||
        text.contains('不存在')) {
      return const PlaybackError(
        kind: PlaybackErrorKind.notFound,
        title: '这段内容找不到了',
        message: '可能是家长把节目下架了，或者文件被移动了。',
        action: '返回',
        retryable: false,
      );
    }

    // 格式不支持
    if (text.contains('format') ||
        text.contains('codec') ||
        text.contains('decoder') ||
        text.contains('unsupported')) {
      return const PlaybackError(
        kind: PlaybackErrorKind.format,
        title: '这段视频播不了',
        message: '视频格式可能不支持，建议换成 MP4（H.264）格式。',
        action: '重试',
        retryable: false,
      );
    }

    // 额度 / 并发
    if (text.contains('quota') || text.contains('locked')) {
      return const PlaybackError(
        kind: PlaybackErrorKind.quota,
        title: '今天的时间用完了',
        message: '可以请家长加一点时间，或者明天再来。',
        action: '知道了',
        retryable: false,
      );
    }
    if (text.contains('concurrent')) {
      return const PlaybackError(
        kind: PlaybackErrorKind.concurrency,
        title: '已经有设备在放了',
        message: '先暂停别的设备，再试一次。',
        action: '重试',
      );
    }

    // 鉴权
    if (text.contains('401') || text.contains('unauthorized') || text.contains('token')) {
      return const PlaybackError(
        kind: PlaybackErrorKind.auth,
        title: '登录已过期',
        message: '重新登录一下就能继续看。',
        action: '重新登录',
        retryable: false,
      );
    }

    return const PlaybackError(
      kind: PlaybackErrorKind.unknown,
      title: '播放出了点问题',
      message: '可以点重试，如果一直不行，在「运维中心」里生成一份反馈发给家人。',
      action: '重试',
    );
  }

  /// 是否值得换一条线路重试（网络类才值得）。
  bool get shouldTryAnotherLine => kind == PlaybackErrorKind.network;

  @override
  String toString() => '$title：$message';
}
