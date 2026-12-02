/// 儿童模式使用的原版素材（从原版 APK `decoded_mobile/res` 抽出）。
///
/// 全部放在 `assets/ukids/` 下，见 `pubspec.yaml` 的 assets 声明。
/// 这里只做**路径集中管理**，避免各处散落字符串。
library;

abstract final class UkidsIcons {
  /// 顶部 Tab：今日（原版 `home_menu_home_default`）。
  static const tabToday = 'assets/ukids/icons/home_menu_home_default.png';

  /// 顶部 Tab：动画。
  static const tabVideo = 'assets/ukids/icons/home_menu_video_default.png';

  /// 顶部 Tab：英文。
  static const tabEnglish = 'assets/ukids/icons/home_menu_english_default.png';

  /// 顶部 Tab：自定义。
  static const tabCustom = 'assets/ukids/icons/home_menu_custom_default.png';

  /// 搜索（顶栏右侧）。
  static const search = 'assets/ukids/icons/ic_child_home_search_btn.png';

  /// 家长入口（顶栏右侧）。
  static const parent = 'assets/ukids/icons/ic_child_home_menu_parent_btn.png';

  /// 顶栏房屋图标（原版 `parent_home_top_house`）。
  static const house = 'assets/ukids/icons/ic_child_home_house.png';

  /// 顶栏奖章图标（原版 `parent_home_top_medal`）。
  static const medal = 'assets/ukids/icons/ic_child_home_medal.png';

  /// 卡片「更多」箭头（原版 `ic_more_today`）。
  static const more = 'assets/ukids/icons/ic_more_today.png';

  /// 任务完成角标（原版 `ic_today_type_finish`）。
  static const complete = 'assets/ukids/icons/ic_today_type_finish.png';

  /* ---------------- 今日任务类型图标 ---------------- */

  static const planVideo = 'assets/ukids/icons/icon_today_plan_video.png';
  static const planAudio = 'assets/ukids/icons/icon_today_plan_fumigation.png';
  static const planHistory = 'assets/ukids/icons/icon_today_plan_history.png';
  static const wordCard = 'assets/ukids/icons/icon_today_recommend_item_word.png';

  /* ---------------- 大图标（模块入口） ---------------- */

  static const fumigation = 'assets/ukids/icons/ic_today_fumigation.png';
  static const reading = 'assets/ukids/icons/ic_today_reading.png';
  static const wordGame = 'assets/ukids/icons/ic_today_word_game.png';

  /* ---------------- 场景封面 ---------------- */

  static const coverMorning = 'assets/ukids/icons/iv_cover_child_morning_call.png';
  static const coverSleep = 'assets/ukids/icons/iv_cover_child_sleep.png';
  static const coverMyList = 'assets/ukids/icons/iv_cover_child_my_list.png';
  static const coverRecent = 'assets/ukids/icons/iv_cover_child_latlely_play.png';
}

abstract final class UkidsImages {
  /// 通用空状态（原版 `empty_data_image`）。
  static const empty = 'assets/ukids/images/empty_data_image.png';

  /// 列表无数据（原版 `class_item_no_data`）。
  static const noData = 'assets/ukids/images/class_item_no_data.png';
}

abstract final class UkidsLottie {
  /// 启动页动画（LottieFiles「Loading animation」，自绘矢量，无外部图片）。
  static const splash = 'assets/ukids/lottie/splash.json';

  /// 儿童模式加载动画（LottieFiles「Walking Orange」，小橙人走路）。
  static const loading = 'assets/ukids/lottie/walking_orange.json';
}
