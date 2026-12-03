import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // 在庫一覧が読みやすい縦長の初期サイズにし、レイアウトが崩れない最小サイズを設ける
    self.title = "FridgeStock"
    self.setContentSize(NSSize(width: 520, height: 760))
    self.contentMinSize = NSSize(width: 360, height: 520)
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
