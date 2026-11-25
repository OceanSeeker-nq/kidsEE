/// Build-time switches.
///
/// Demo hints (default account and parent PIN) are only compiled in when the
/// app is built with `--dart-define=DEMO_MODE=true`. Family deployments should
/// keep this off and change the seeded credentials.
const bool kDemoMode = bool.fromEnvironment('DEMO_MODE', defaultValue: false);
