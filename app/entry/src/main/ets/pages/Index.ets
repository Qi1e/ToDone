import { Colors } from '../common/Theme';
import { HomeScreen } from '../components/HomeScreen';
import { HomeTab } from '../components/HomeNavigation';
import { CardRoute } from '../widget/CardRoute';

@Entry
@Component
struct Index {
  @State private foreground: boolean = true;
  @State private homeReady: boolean = !CardRoute.hasPending();
  private handleBack: () => boolean = () => false;

  onPageShow(): void {
    this.foreground = true;
    // 桌面冷启动不先渲染卡堆，返回首页或跳转失败时再挂载。
    CardRoute.open(this.getUIContext()).then((opened: boolean) => {
      if (!opened) this.homeReady = true;
    });
  }
  onPageHide(): void { this.foreground = false; }
  onBackPress(): boolean { return this.handleBack(); }

  build() {
    Column() {
      if (this.homeReady) {
        HomeScreen({ initialTab: HomeTab.Cards, foreground: this.foreground,
          registerBack: (handler: () => boolean) => { this.handleBack = handler; } })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Colors.bg)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
