import { DesktopForm } from '../DesktopForm';

let storage = new LocalStorage();

@Entry(storage)
@Component
struct SingleMatterCard {
  @LocalStorageProp('formId') formId: string = '';
  @LocalStorageProp('revision') revision: number = 0;
  @LocalStorageProp('refresh') refresh: number = 0;
  @LocalStorageProp('single') payload: string = '';
  @LocalStorageProp('completedOperationId') completed: string = '';
  @LocalStorageProp('listView') listView: string = '';
  @LocalStorageProp('saveError') error: string = '';
  @LocalStorageProp('rejectedOperationId') rejected: string = '';

  build() {
    Column() {
      DesktopForm({ formId: this.formId, revision: this.revision, refresh: this.refresh, listView: this.listView,
        payload: this.payload, summary: false, completed: this.completed, rejected: this.rejected, error: this.error })
    }.width('100%').height('100%')
  }
}
