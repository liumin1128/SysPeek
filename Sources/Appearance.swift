import Foundation

/// 外观策略：在不改布局、不改交互、不提最低系统版本的前提下，
/// 让 macOS 26+ 的系统材质（Liquid Glass 风格）透出来。
///
/// - macOS 26 起：`NSPopover` / `NSWindow` / 标准控件已经由系统画成新材质。
///   本项目不再用不透明渐变盖住面板背景，让 popover 的系统材质透出。
///   设置页仍保持原来的自绘渐变：26+ 的 `NSVisualEffectView` 在浅色桌面上
///   会发灰、降低文字对比度，v1.4.13 已回滚，不做系统材质。
///   没有引用 `NSGlassEffectView`，因此仍然可以用旧 SDK 编译，
///   最低系统仍然是 macOS 13。
/// - macOS 13–25：保持原来的自绘渐变，观感、布局和交互完全不变。
/// - 离屏预览（`--render-*`）没有窗口背景，系统材质无法正确渲染；
///   预览默认走旧的平面外观，需要检查 26+ 布局时传 `--material`。
enum AppearancePolicy {
    /// 强制使用原来的自绘表面。仅供离屏预览使用。
    static var forceLegacySurface = false

    /// 是否让系统材质透出。
    static var usesSystemMaterial: Bool {
        !forceLegacySurface && ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
    }
}
