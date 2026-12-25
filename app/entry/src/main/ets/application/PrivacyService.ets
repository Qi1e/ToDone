import { common } from '@kit.AbilityKit';
import { privacyManager } from '@kit.AppGalleryKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { HostedPrivacyLink, selectPrivacyStatementUrl } from '../domain/PrivacyLink';

const NOT_CONFIGURED_CODE: number = 1006700003;

export async function openPrivacyStatement(context: common.UIAbilityContext): Promise<string> {
  if (!canIUse('SystemCapability.AppGalleryService.PrivacyManager')) {
    return '当前设备暂不支持打开应用市场托管的隐私声明';
  }
  let url: string | undefined = undefined;
  try {
    const info: privacyManager.AppPrivacyMgmtInfo = privacyManager.getAppPrivacyMgmtInfo();
    const links: HostedPrivacyLink[] = [];
    for (let i = 0; i < info.privacyInfo.length; i++) {
      const item: privacyManager.AppPrivacyLink = info.privacyInfo[i];
      links.push({ type: item.type, url: item.url });
    }
    url = selectPrivacyStatementUrl(links, privacyManager.AppPrivacyLinkType.PRIVACY_STATEMENT_LINK);
  } catch (err) {
    const code = (err as BusinessError).code;
    if (code === NOT_CONFIGURED_CODE) {
      return '当前版本尚未接入华为隐私声明托管，正式上架后可查看';
    }
    return '暂未读取到隐私声明，请稍后重试';
  }
  if (!url) {
    return '暂未读取到隐私声明链接，请稍后重试';
  }
  try {
    await context.openLink(url, { appLinkingOnly: false });
    return '';
  } catch (err) {
    return '暂时无法打开隐私声明，请检查网络连接后重试';
  }
}
