// Port of feature/scan-qr-code QrTypeEditSheet, editor/* (Wi-Fi, SMS, Geo, Email, Phone, Contact, Calendar edit
// fields), QrTypeInfoItem + QrInfo (the parsed-content card) and QrType.toIntent() (its open button), and
// core/ui ContactPicker (ContactPickerButton).
import { common, Want } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { contact } from '@kit.ContactsKit';
import { calendarManager } from '@kit.CalendarKit';
import { call } from '@kit.TelephonyKit';
import { appSettings } from '../../common/Settings';
import { tr } from '../../common/Strings';
import { ColorScheme, mixColors } from '../../common/Theme';
import * as Sh from '../../components/Shapes';
import { buttonShadow, containerBorder, motion } from '../../common/Container';
import { showCopiedToast, showFailureToast } from '../../common/Toast';
import { AppIcon } from '../../components/AppIcon';
import { IconBox } from '../../components/IconBox';
import { ModalSheet } from '../../components/ModalSheet';
import { DataSelector } from '../../components/DataSelector';
import { byIndex } from '../../components/Shapes';
import {
  blank, COMPLEX_KINDS, formatDateTime, geoText, QR_CALENDAR, QR_CONTACT, QR_EMAIL, QR_GEO, QR_PHONE, QR_SMS,
  QR_WIFI, QrAddress, QrEmailAddr, QrPhone, QrType, qrTypeIcon, qrTypeName, updateFormattedName, updateRaw,
  WIFI_ENCRYPTIONS
} from '../../common/QrTypes';

function ctx(): common.UIAbilityContext {
  return AppStorage.get<common.UIAbilityContext>('abilityContext')!;
}

// mixedContainer = tertiaryContainer.blend(primaryContainer, 0.4)
export function mixedContainer(c: ColorScheme): string {
  return mixColors(c.primaryContainer, c.tertiaryContainer, 0.4);
}

export function onMixedContainer(c: ColorScheme): string {
  return mixColors(c.onPrimaryContainer, c.onTertiaryContainer, 0.4);
}

// ---------------------------------------------------------------- RoundedTextField with a start icon

@ComponentV2
export struct QrTextField {
  @Param label: string = '';
  @Param value: string = '';
  @Param icon: string = '';
  @Param singleLine: boolean = true;
  @Param inputType: InputType = InputType.Normal;
  @Param readOnly: boolean = false;
  @Param radius: BorderRadiuses | number = 12;
  @Event onChange: (v: string) => void = () => {
  };
  @Local focused: boolean = false;
  colors: ColorScheme = appSettings.colors;

  floating(): boolean {
    return this.focused || this.value.length > 0;
  }

  @Builder
  Field() {
    if (this.singleLine) {
      TextInput({ text: this.value, placeholder: this.floating() ? '' : this.label })
        .type(this.inputType)
        .fontSize(16)
        .fontColor(this.colors.onSurface)
        .placeholderColor(this.colors.onSurfaceVariant)
        .placeholderFont({ size: 16 })
        .backgroundColor(Color.Transparent)
        .focusable(!this.readOnly)
        .showPasswordIcon(false)
        .padding({ left: 0, right: 12, top: this.floating() ? 0 : 0, bottom: 0 })
        .height(this.floating() ? 30 : 54)
        .borderRadius(0)
        .onFocus(() => {
          this.focused = true;
        })
        .onBlur(() => {
          this.focused = false;
        })
        .onChange((v: string) => {
          if (v !== this.value) {
            this.onChange(v);
          }
        })
    } else {
      TextArea({ text: this.value, placeholder: this.floating() ? '' : this.label })
        .fontSize(16)
        .fontColor(this.colors.onSurface)
        .placeholderColor(this.colors.onSurfaceVariant)
        .placeholderFont({ size: 16 })
        .backgroundColor(Color.Transparent)
        .enabled(!this.readOnly)
        .constraintSize({ minHeight: this.floating() ? 30 : 54 })
        .padding({ left: 0, right: 12, top: this.floating() ? 2 : 16, bottom: this.floating() ? 8 : 10 })
        .borderRadius(0)
        .onFocus(() => {
          this.focused = true;
        })
        .onBlur(() => {
          this.focused = false;
        })
        .onChange((v: string) => {
          if (v !== this.value) {
            this.onChange(v);
          }
        })
    }
  }

  build() {
    Row() {
      if (this.icon.length > 0) {
        AppIcon({ name: this.icon, color: this.focused ? this.colors.primary : this.colors.onSurfaceVariant })
          .margin({ left: 12, right: 12 })
      }
      Column() {
        if (this.floating()) {
          Text(this.label)
            .fontSize(12)
            .fontColor(this.focused ? this.colors.primary : this.colors.onSurfaceVariant)
            .margin({ top: 8 })
        }
        this.Field()
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .padding({ left: this.icon.length > 0 ? 0 : 16, bottom: this.floating() ? 6 : 0 })
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .borderRadius(this.radius)
    .border({ width: this.focused ? 2 : 1, color: this.focused ? this.colors.primary : this.colors.outline })
    .backgroundColor(this.colors.surfaceContainerHighest)
    .onClick(() => {
      // a read-only field (dates) is not focusable
    })
  }
}

// TitleItem: IconShapeContainer + title
@Builder
function TitleItem(text: string, icon: string, colors: ColorScheme) {
  Row() {
    IconBox({ name: icon })
    Text(text)
      .fontSize(18)
      .fontWeight(FontWeight.Medium)
      .fontColor(colors.onSurface)
      .margin({ left: 12 })
      .layoutWeight(1)
  }
  .width('100%')
  .padding({ top: 8, bottom: 8 })
}

// ---------------------------------------------------------------- ContactPickerButton

export class PickedContact {
  q: QrType = QrType.of(QR_CONTACT);
}

function str(s: string | undefined): string {
  return s ?? '';
}

// Contact (system picker) -> QrType.Contact (Contact.toQrType(); the system label ids are kept as they come, as
// the source keeps the ContactsContract types)
export function contactToQr(c: contact.Contact): QrType {
  const q = QrType.of(QR_CONTACT);
  const n = c.name;
  if (n !== undefined) {
    q.name.first = str(n.givenName);
    q.name.formattedName = str(n.fullName);
    q.name.last = str(n.familyName);
    q.name.middle = str(n.middleName);
    q.name.prefix = str(n.namePrefix);
    q.name.pronunciation = [str(n.givenNamePhonetic), str(n.middleNamePhonetic), str(n.familyNamePhonetic)]
      .filter((s: string) => s.length > 0).join(' ');
    q.name.suffix = str(n.nameSuffix);
  }
  (c.phoneNumbers ?? []).forEach((p: contact.PhoneNumber) => q.phones.push(QrPhone.of(p.phoneNumber,
    p.labelId ?? 0)));
  (c.emails ?? []).forEach((e: contact.Email) => q.emails.push(QrEmailAddr.of(e.email, e.labelId ?? 0)));
  (c.postalAddresses ?? []).forEach((a: contact.PostalAddress) => {
    if (!blank(a.postalAddress)) {
      q.addresses.push(QrAddress.of(a.postalAddress.split('\n'), a.labelId ?? 0));
    }
  });
  (c.websites ?? []).forEach((w: contact.Website) => {
    if (!blank(w.website)) {
      q.urls.push(w.website);
    }
  });
  if (c.organization !== undefined) {
    q.organization = str(c.organization.name);
    q.title = str(c.organization.title);
  }
  return q;
}

// rememberContactPicker: the system contact picker (HarmonyOS needs no contacts permission for it)
export async function pickContact(): Promise<QrType | undefined> {
  try {
    const list = await contact.selectContacts({ isMultiSelect: false });
    if (list.length === 0) {
      return undefined;
    }
    return contactToQr(list[0]);
  } catch (e) {
    showFailureToast((e as BusinessError).message ?? `${e}`);
    return undefined;
  }
}

@ComponentV2
struct ContactPickerButton {
  @Event onPicked: (q: QrType) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  build() {
    Row() {
      AppIcon({ name: 'Rounded.Person', color: onMixedContainer(this.colors) })
      Text(tr('pick_contact'))
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(onMixedContainer(this.colors))
        .margin({ left: 4 })
    }
    .width('100%')
    .height(40)
    .justifyContent(FlexAlign.Center)
    .borderRadius(20)
    .backgroundColor(mixedContainer(this.colors))
    .onClick(async () => {
      const q = await pickContact();
      if (q !== undefined) {
        this.onPicked(q);
      }
    })
  }
}

// ---------------------------------------------------------------- the edit fields

@ComponentV2
struct QrWifiEditField {
  @Param value: QrType = QrType.of(QR_WIFI);
  @Event onValueChange: (q: QrType) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  edit(f: (q: QrType) => void): void {
    const q = this.value.copy();
    f(q);
    this.onValueChange(q);
  }

  build() {
    Column({ space: 8 }) {
      TitleItem(tr('wifi_configuration'), 'Outlined.Build', this.colors)
      QrTextField({
        label: tr('ssid'), value: this.value.ssid, icon: 'Rounded.TextFields', singleLine: false,
        onChange: (v: string) => this.edit((q: QrType) => {
          q.ssid = v;
        })
      })
      if (this.value.encryption !== 0) {
        QrTextField({
          // KeyboardType.Password without a visual transformation: the text stays readable
          label: tr('password'), value: this.value.password, icon: 'Rounded.Password',
          onChange: (v: string) => this.edit((q: QrType) => {
            q.password = v;
          })
        })
          .transition(TransitionEffect.OPACITY.animation({ duration: motion(200) }))
      }
      DataSelector({
        title: tr('security'),
        icon: 'Rounded.Security',
        entries: WIFI_ENCRYPTIONS,
        selected: this.value.encryption,
        selectedChipIcon: 'Outlined.CheckCircle',
        selectedColor: this.colors.secondaryContainer,
        selectedContentColor: this.colors.onSecondaryContainer,
        wrap: true,
        onSelect: (i: number) => this.edit((q: QrType) => {
          q.encryption = i;
        })
      })
    }
    .width('100%')
  }
}

@ComponentV2
struct QrPhoneEditField {
  @Param value: QrType = QrType.of(QR_PHONE);
  @Event onValueChange: (q: QrType) => void = () => {
  };

  build() {
    Column({ space: 8 }) {
      QrTextField({
        label: tr('phone'), value: this.value.number, icon: 'Rounded.HashTag', inputType: InputType.PhoneNumber,
        onChange: (v: string) => {
          const q = this.value.copy();
          q.number = v;
          this.onValueChange(q);
        }
      })
      ContactPickerButton({
        onPicked: (c: QrType) => {
          const q = this.value.copy();
          q.number = c.phones.length > 0 ? c.phones[0].number : '';
          this.onValueChange(q);
        }
      })
    }
    .width('100%')
  }
}

@ComponentV2
struct QrSmsEditField {
  @Param value: QrType = QrType.of(QR_SMS);
  @Event onValueChange: (q: QrType) => void = () => {
  };

  edit(f: (q: QrType) => void): void {
    const q = this.value.copy();
    f(q);
    this.onValueChange(q);
  }

  build() {
    Column({ space: 8 }) {
      QrTextField({
        label: tr('phone'), value: this.value.phoneNumber, icon: 'Rounded.HashTag',
        inputType: InputType.PhoneNumber,
        onChange: (v: string) => this.edit((q: QrType) => {
          q.phoneNumber = v;
        })
      })
      QrTextField({
        label: tr('message'), value: this.value.message, icon: 'Outlined.NoteSticky', singleLine: false,
        onChange: (v: string) => this.edit((q: QrType) => {
          q.message = v;
        })
      })
      ContactPickerButton({
        onPicked: (c: QrType) => this.edit((q: QrType) => {
          q.phoneNumber = c.phones.length > 0 ? c.phones[0].number : '';
        })
      })
    }
    .width('100%')
  }
}

// String.filterDecimal(): digits, one '.', a leading '-'
function filterDecimal(s: string): string {
  let out = '';
  let dot = false;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (c >= '0' && c <= '9') {
      out += c;
    } else if ((c === '.' || c === ',') && !dot) {
      out += '.';
      dot = true;
    } else if (c === '-' && out.length === 0) {
      out += c;
    }
  }
  return out;
}

@ComponentV2
struct QrGeoEditField {
  @Param value: QrType = QrType.of(QR_GEO);
  @Event onValueChange: (q: QrType) => void = () => {
  };
  @Local latitude: string = '';
  @Local longitude: string = '';

  aboutToAppear(): void {
    this.latitude = geoText(this.value.latitude);
    this.longitude = geoText(this.value.longitude);
  }

  build() {
    Column({ space: 8 }) {
      QrTextField({
        label: tr('latitude'), value: this.latitude, icon: 'Outlined.Latitude', inputType: InputType.NUMBER_DECIMAL,
        onChange: (v: string) => {
          this.latitude = filterDecimal(v);
          const n = Number(this.latitude);
          if (this.latitude.length > 0 && !isNaN(n)) {
            const q = this.value.copy();
            q.latitude = Math.min(90, Math.max(-90, n));
            this.onValueChange(q);
          }
        }
      })
      QrTextField({
        label: tr('longitude'), value: this.longitude, icon: 'Outlined.Longitude',
        inputType: InputType.NUMBER_DECIMAL,
        onChange: (v: string) => {
          this.longitude = filterDecimal(v);
          const n = Number(this.longitude);
          if (this.longitude.length > 0 && !isNaN(n)) {
            const q = this.value.copy();
            q.longitude = Math.min(180, Math.max(-180, n));
            this.onValueChange(q);
          }
        }
      })
    }
    .width('100%')
  }
}

@ComponentV2
struct QrEmailEditField {
  @Param value: QrType = QrType.of(QR_EMAIL);
  @Event onValueChange: (q: QrType) => void = () => {
  };

  edit(f: (q: QrType) => void): void {
    const q = this.value.copy();
    f(q);
    this.onValueChange(q);
  }

  build() {
    Column({ space: 8 }) {
      QrTextField({
        label: tr('address'), value: this.value.address, icon: 'Rounded.AlternateEmail', inputType: InputType.Email,
        onChange: (v: string) => this.edit((q: QrType) => {
          q.address = v;
        })
      })
      QrTextField({
        label: tr('subject'), value: this.value.subject, icon: 'Outlined.Topic', singleLine: false,
        onChange: (v: string) => this.edit((q: QrType) => {
          q.subject = v;
        })
      })
      QrTextField({
        label: tr('body'), value: this.value.body, icon: 'Rounded.ShortText', singleLine: false,
        onChange: (v: string) => this.edit((q: QrType) => {
          q.body = v;
        })
      })
    }
    .width('100%')
  }
}

function tomorrow(): Date {
  const d = new Date();
  d.setDate(d.getDate() + 1);
  return d;
}

@ComponentV2
struct QrCalendarEditField {
  @Param value: QrType = QrType.of(QR_CALENDAR);
  @Event onValueChange: (q: QrType) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  // LaunchedEffect(Unit): the date range picker's initial selection (now .. tomorrow) is applied at once
  aboutToAppear(): void {
    if (this.value.start === undefined || this.value.end === undefined) {
      const q = this.value.copy();
      q.start = this.startDate();
      q.end = this.endDate();
      setTimeout(() => this.onValueChange(q), 0);
    }
  }

  startDate(): Date {
    return this.value.start ?? new Date();
  }

  endDate(): Date {
    return this.value.end ?? tomorrow();
  }

  edit(f: (q: QrType) => void): void {
    const q = this.value.copy();
    f(q);
    this.onValueChange(q);
  }

  // EnhancedTimePickerDialog
  pickTime(isStart: boolean): void {
    const base = isStart ? this.startDate() : this.endDate();
    this.getUIContext().showTimePickerDialog({
      selected: base,
      useMilitaryTime: true,
      onAccept: (r: TimePickerResult) => {
        const d = new Date(base.getTime());
        d.setHours(r.hour ?? d.getHours(), r.minute ?? d.getMinutes());
        this.edit((q: QrType) => {
          if (isStart) {
            q.start = d;
          } else {
            q.end = d;
          }
        });
      }
    });
  }

  // EnhancedDateRangePickerDialog: the start day, then the end day (HarmonyOS's stock date picker picks one day);
  // the times of day are kept
  pickRange(): void {
    const start = this.startDate();
    const end = this.endDate();
    this.getUIContext().showDatePickerDialog({
      selected: start,
      onDateAccept: (s: Date) => {
        this.getUIContext().showDatePickerDialog({
          selected: end.getTime() < s.getTime() ? s : end,
          start: s,
          onDateAccept: (e: Date) => {
            const ns = new Date(s.getFullYear(), s.getMonth(), s.getDate(), start.getHours(), start.getMinutes());
            const ne = new Date(e.getFullYear(), e.getMonth(), e.getDate(), end.getHours(), end.getMinutes());
            this.edit((q: QrType) => {
              q.start = ns;
              q.end = ne;
            });
          }
        });
      }
    });
  }

  @Builder
  EditButton(icon: string, radius: BorderRadiuses | number, action: () => void) {
    Column() {
      AppIcon({ name: icon, color: this.colors.onSecondaryContainer })
    }
    .width(48)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .borderRadius(radius)
    .backgroundColor(this.colors.secondaryContainer)
    .onClick(action)
  }

  build() {
    Column({ space: 8 }) {
      QrTextField({
        label: tr('summary'), value: this.value.summary, icon: 'Outlined.Event',
        onChange: (v: string) => this.edit((q: QrType) => {
          q.summary = v;
        })
      })
      QrTextField({
        label: tr('description'), value: this.value.description, icon: 'Outlined.Description', singleLine: false,
        onChange: (v: string) => this.edit((q: QrType) => {
          q.description = v;
        })
      })
      QrTextField({
        label: tr('location'), value: this.value.location, icon: 'Outlined.Place',
        onChange: (v: string) => this.edit((q: QrType) => {
          q.location = v;
        })
      })
      QrTextField({
        label: tr('organizer'), value: this.value.organizer, icon: 'Outlined.Person',
        onChange: (v: string) => this.edit((q: QrType) => {
          q.organizer = v;
        })
      })
      Row({ space: 4 }) {
        Column({ space: 4 }) {
          Row({ space: 4 }) {
            QrTextField({
              label: tr('start_date'), value: formatDateTime(this.startDate()), icon: 'Rounded.Start',
              readOnly: true, radius: { topLeft: 12, bottomLeft: 12, topRight: 4, bottomRight: 4 }
            })
              .layoutWeight(1)
            this.EditButton('Rounded.MiniEdit', { topLeft: 4, bottomLeft: 4, topRight: 12, bottomRight: 12 },
              () => this.pickTime(true))
          }
          .height(64)

          Row({ space: 4 }) {
            QrTextField({
              label: tr('end_date'), value: formatDateTime(this.endDate()), icon: 'Outlined.Flag',
              readOnly: true, radius: { topLeft: 12, bottomLeft: 12, topRight: 4, bottomRight: 4 }
            })
              .layoutWeight(1)
            this.EditButton('Rounded.MiniEdit', { topLeft: 4, bottomLeft: 4, topRight: 12, bottomRight: 12 },
              () => this.pickTime(false))
          }
          .height(64)
        }
        .layoutWeight(1)

        this.EditButton('Outlined.DateRange', 12, () => this.pickRange())
      }
      .width('100%')
      .height(132)

      QrTextField({
        label: tr('status'), value: this.value.status, icon: 'Outlined.Info',
        onChange: (v: string) => this.edit((q: QrType) => {
          q.status = v;
        })
      })
    }
    .width('100%')
  }
}

@ComponentV2
struct RemovableTextField {
  @Param value: string = '';
  @Param label: string = '';
  @Param icon: string = '';
  @Param inputType: InputType = InputType.Normal;
  @Event onChange: (v: string) => void = () => {
  };
  @Event onRemove: () => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  build() {
    Row() {
      QrTextField({
        label: this.label, value: this.value, icon: this.icon, inputType: this.inputType,
        onChange: (v: string) => this.onChange(v)
      })
        .layoutWeight(1)
      Button({ type: ButtonType.Circle }) {
        AppIcon({ name: 'Outlined.RemoveCircle', color: this.colors.error })
      }
      .width(48)
      .height(48)
      .backgroundColor(Color.Transparent)
      .onClick(() => this.onRemove())
    }
    .width('100%')
  }
}

@Builder
function AddButton(title: string, colors: ColorScheme, action: () => void) {
  Row() {
    AppIcon({ name: 'Rounded.Add', color: colors.onSecondaryContainer })
    Text(title)
      .fontSize(14)
      .fontWeight(FontWeight.Medium)
      .fontColor(colors.onSecondaryContainer)
      .margin({ left: 4 })
  }
  .width('100%')
  .height(40)
  .justifyContent(FlexAlign.Center)
  .borderRadius(20)
  .backgroundColor(colors.secondaryContainer)
  .shadow(buttonShadow(0.5))
  .onClick(action)
}

@ComponentV2
struct QrContactEditField {
  @Param value: QrType = QrType.of(QR_CONTACT);
  @Event onValueChange: (q: QrType) => void = () => {
  };
  colors: ColorScheme = appSettings.colors;

  edit(f: (q: QrType) => void): void {
    const q = this.value.copy();
    f(q);
    this.onValueChange(q);
  }

  // NameEditField: onValueChange(it.updateFormattedName())
  editName(f: (q: QrType) => void): void {
    const q = this.value.copy();
    f(q);
    this.onValueChange(updateFormattedName(q));
  }

  build() {
    Column({ space: 8 }) {
      ContactPickerButton({ onPicked: (c: QrType) => this.onValueChange(c) })

      TitleItem(tr('contact_info'), 'Outlined.Person', this.colors)
      QrTextField({
        label: tr('first_name'), value: this.value.name.first, icon: 'Outlined.SupervisedUserCircle',
        onChange: (v: string) => this.editName((q: QrType) => {
          q.name.first = v;
        })
      })
      QrTextField({
        label: tr('middle_name'), value: this.value.name.middle, icon: 'Outlined.SupervisedUserCircle',
        onChange: (v: string) => this.editName((q: QrType) => {
          q.name.middle = v;
        })
      })
      QrTextField({
        label: tr('last_name'), value: this.value.name.last, icon: 'Outlined.SupervisedUserCircle',
        onChange: (v: string) => this.editName((q: QrType) => {
          q.name.last = v;
        })
      })
      QrTextField({
        label: tr('prefix'), value: this.value.name.prefix, icon: 'Filled.Prefix',
        onChange: (v: string) => this.editName((q: QrType) => {
          q.name.prefix = v;
        })
      })
      QrTextField({
        label: tr('suffix'), value: this.value.name.suffix, icon: 'Filled.Suffix',
        onChange: (v: string) => this.editName((q: QrType) => {
          q.name.suffix = v;
        })
      })
      QrTextField({
        label: tr('pronunciation'), value: this.value.name.pronunciation, icon: 'Outlined.RecordVoiceOver',
        onChange: (v: string) => this.editName((q: QrType) => {
          q.name.pronunciation = v;
        })
      })
      QrTextField({
        label: tr('organization'), value: this.value.organization, icon: 'Rounded.Business',
        onChange: (v: string) => this.edit((q: QrType) => {
          q.organization = v;
        })
      })
      QrTextField({
        label: tr('title'), value: this.value.title, icon: 'Outlined.Badge',
        onChange: (v: string) => this.edit((q: QrType) => {
          q.title = v;
        })
      })

      // PhonesEnterBlock
      TitleItem(tr('phones'), 'Outlined.Call', this.colors)
      ForEach(this.value.phones, (p: QrPhone, i: number) => {
        RemovableTextField({
          value: p.number, label: `${tr('phone')} ${i + 1}`, icon: 'Rounded.HashTag',
          inputType: InputType.PhoneNumber,
          onChange: (v: string) => this.edit((q: QrType) => {
            q.phones[i].number = v;
          }),
          onRemove: () => this.edit((q: QrType) => {
            q.phones.splice(i, 1);
          })
        })
      }, (p: QrPhone, i: number) => `${i}/${this.value.phones.length}`)
      AddButton(tr('add_phone'), this.colors, () => this.edit((q: QrType) => {
        q.phones.push(new QrPhone());
      }))

      // EmailsEnterBlock
      TitleItem(tr('emails'), 'Outlined.Email', this.colors)
      ForEach(this.value.emails, (e: QrEmailAddr, i: number) => {
        RemovableTextField({
          value: e.address, label: `${tr('email')} ${i + 1}`, icon: 'Rounded.AlternateEmail',
          inputType: InputType.Email,
          onChange: (v: string) => this.edit((q: QrType) => {
            q.emails[i].address = v;
          }),
          onRemove: () => this.edit((q: QrType) => {
            q.emails.splice(i, 1);
          })
        })
      }, (e: QrEmailAddr, i: number) => `${i}/${this.value.emails.length}`)
      AddButton(tr('add_email'), this.colors, () => this.edit((q: QrType) => {
        q.emails.push(new QrEmailAddr());
      }))

      // AddressesEnterBlock
      TitleItem(tr('addresses'), 'Outlined.Home', this.colors)
      ForEach(this.value.addresses, (a: QrAddress, i: number) => {
        RemovableTextField({
          value: a.addressLines.join(', '), label: `${tr('address')} ${i + 1}`, icon: 'Outlined.Place',
          onChange: (v: string) => this.edit((q: QrType) => {
            q.addresses[i].addressLines = v.split(',').map((s: string) => s.trim());
          }),
          onRemove: () => this.edit((q: QrType) => {
            q.addresses.splice(i, 1);
          })
        })
      }, (a: QrAddress, i: number) => `${i}/${this.value.addresses.length}`)
      AddButton(tr('add_address'), this.colors, () => this.edit((q: QrType) => {
        q.addresses.push(new QrAddress());
      }))

      // UrlsEnterBlock
      TitleItem(tr('urls'), 'Rounded.Public', this.colors)
      ForEach(this.value.urls, (u: string, i: number) => {
        RemovableTextField({
          value: u, label: `${tr('website')} ${i + 1}`, icon: 'Rounded.Link', inputType: InputType.URL,
          onChange: (v: string) => this.edit((q: QrType) => {
            q.urls[i] = v;
          }),
          onRemove: () => this.edit((q: QrType) => {
            q.urls.splice(i, 1);
          })
        })
      }, (u: string, i: number) => `${i}/${this.value.urls.length}`)
      AddButton(tr('add_website'), this.colors, () => this.edit((q: QrType) => {
        q.urls.push('');
      }))
    }
    .width('100%')
  }
}

// ---------------------------------------------------------------- QrTypeEditSheet

@ComponentV2
export struct QrTypeEditSheet {
  // the current content when it is a Complex type, else undefined (create)
  @Param qrType?: QrType = undefined;
  @Event onSave: (q: QrType) => void = () => {
  };
  @Event onDismiss: () => void = () => {
  };
  @Local edited: QrType = QrType.of(QR_WIFI);
  colors: ColorScheme = appSettings.colors;

  aboutToAppear(): void {
    this.edited = this.qrType !== undefined ? this.qrType.copy() : QrType.of(QR_WIFI);
  }

  @Builder
  Content() {
    Column({ space: 8 }) {
      DataSelector({
        entries: COMPLEX_KINDS.map((k: string) => qrTypeName(k)),
        chipIcons: COMPLEX_KINDS.map((k: string) => qrTypeIcon(k)),
        selected: COMPLEX_KINDS.indexOf(this.edited.kind),
        wrap: true,
        behaveAsContainer: true,
        containerColor: this.colors.surfaceContainer,
        onSelect: (i: number) => {
          const kind = COMPLEX_KINDS[i];
          // the original content again when its own type is chosen, else an empty one
          this.edited = this.qrType !== undefined && this.qrType.kind === kind ? this.qrType.copy() :
          QrType.of(kind);
        }
      })

      // QrEditField: AnimatedContent keyed by the type, in a large container (12 vp padding)
      Column() {
        if (this.edited.kind === QR_WIFI) {
          QrWifiEditField({ value: this.edited, onValueChange: (q: QrType) => {
            this.edited = q;
          } })
        } else if (this.edited.kind === QR_PHONE) {
          QrPhoneEditField({ value: this.edited, onValueChange: (q: QrType) => {
            this.edited = q;
          } })
        } else if (this.edited.kind === QR_SMS) {
          QrSmsEditField({ value: this.edited, onValueChange: (q: QrType) => {
            this.edited = q;
          } })
        } else if (this.edited.kind === QR_EMAIL) {
          QrEmailEditField({ value: this.edited, onValueChange: (q: QrType) => {
            this.edited = q;
          } })
        } else if (this.edited.kind === QR_GEO) {
          QrGeoEditField({ value: this.edited, onValueChange: (q: QrType) => {
            this.edited = q;
          } })
        } else if (this.edited.kind === QR_CALENDAR) {
          QrCalendarEditField({ value: this.edited, onValueChange: (q: QrType) => {
            this.edited = q;
          } })
        } else {
          QrContactEditField({ value: this.edited, onValueChange: (q: QrType) => {
            this.edited = q;
          } })
        }
      }
      .width('100%')
      .padding(12)
      .margin({ top: 4 })
      .borderRadius(20)
      .border(containerBorder(this.colors))
      .backgroundColor(this.colors.surfaceContainer)
    }
    .width('100%')
    .padding({ top: 16, bottom: 16 })
    .alignItems(HorizontalAlign.Center)
  }

  build() {
    ModalSheet({
      titleIcon: 'Outlined.QrCode',
      title: tr(this.qrType === undefined ? 'create_barcode' : 'edit_barcode'),
      confirmText: tr('save'),
      confirmPrimary: true,
      confirmEnabled: !this.edited.isEmpty(),
      maxContentHeight: 640,
      content: () => {
        this.Content()
      },
      onDismiss: () => this.onDismiss(),
      onConfirm: () => {
        if (this.edited.isEmpty()) {
          return;
        }
        this.onSave(updateRaw(this.edited));
        this.onDismiss();
      }
    })
  }
}

// ---------------------------------------------------------------- QrTypeInfoItem

export class InfoEntry {
  icon: string = '';
  text: string = '';
  canCopy: boolean = false;

  static of(icon: string, text: string): InfoEntry {
    const e = new InfoEntry();
    e.icon = icon;
    e.canCopy = !blank(text);
    e.text = e.canCopy ? text : tr('not_specified');
    return e;
  }
}

// rememberQrInfo(qrType).data
export function qrInfoEntries(q: QrType): InfoEntry[] {
  const res: InfoEntry[] = [];
  switch (q.kind) {
    case QR_CALENDAR:
      res.push(InfoEntry.of('Outlined.Event', q.summary));
      res.push(InfoEntry.of('Outlined.Description', q.description));
      res.push(InfoEntry.of('Outlined.Place', q.location));
      res.push(InfoEntry.of('Outlined.Person', q.organizer));
      res.push(InfoEntry.of('Rounded.Start', q.start !== undefined ? formatDateTime(q.start) : ''));
      res.push(InfoEntry.of('Outlined.Flag', q.end !== undefined ? formatDateTime(q.end) : ''));
      res.push(InfoEntry.of('Outlined.Info', q.status));
      break;
    case QR_CONTACT:
      res.push(InfoEntry.of('Outlined.Person', q.name.formattedName.replace(/\\/g, '')));
      if (!blank(q.name.pronunciation)) {
        res.push(InfoEntry.of('Outlined.RecordVoiceOver', q.name.pronunciation));
      }
      res.push(InfoEntry.of('Rounded.Business', q.organization));
      res.push(InfoEntry.of('Outlined.Badge', q.title));
      {
        const e = InfoEntry.of('Outlined.Phone', q.phones.map((p: QrPhone) => p.number).join('\n'));
        e.canCopy = q.phones.length > 0;
        res.push(e);
        const m = InfoEntry.of('Rounded.AlternateEmail', q.emails.map((x: QrEmailAddr) => x.address).join('\n'));
        m.canCopy = q.emails.length > 0;
        res.push(m);
        const u = InfoEntry.of('Rounded.Link', q.urls.join('\n'));
        u.canCopy = q.urls.length > 0;
        res.push(u);
        const a = InfoEntry.of('Outlined.Home',
          q.addresses.map((x: QrAddress) => x.addressLines.join(' ')).join('\n'));
        a.canCopy = q.addresses.length > 0;
        res.push(a);
      }
      break;
    case QR_SMS:
      res.push(InfoEntry.of('Outlined.NoteSticky', q.message));
      res.push(InfoEntry.of('Outlined.Phone', q.phoneNumber));
      break;
    case QR_PHONE:
      res.push(InfoEntry.of('Rounded.HashTag', q.number));
      break;
    case QR_GEO:
      res.push(InfoEntry.of('Outlined.Latitude', geoText(q.latitude)));
      res.push(InfoEntry.of('Outlined.Longitude', geoText(q.longitude)));
      break;
    case QR_EMAIL:
      res.push(InfoEntry.of('Rounded.AlternateEmail', q.address));
      res.push(InfoEntry.of('Outlined.Topic', q.subject));
      res.push(InfoEntry.of('Rounded.ShortText', q.body));
      break;
    case QR_WIFI: {
      const ssid = InfoEntry.of('Rounded.TextFields', q.ssid);
      if (q.encryption === 0) {
        const open = InfoEntry.of('Rounded.Public', tr('open_network'));
        open.canCopy = false;
        res.push(open);
        res.push(ssid);
      } else {
        const sec = InfoEntry.of('Rounded.Security', WIFI_ENCRYPTIONS[q.encryption]);
        sec.canCopy = false;
        res.push(sec);
        res.push(ssid);
        res.push(InfoEntry.of('Rounded.Password', q.password));
      }
      break;
    }
    default:
      break;
  }
  return res;
}

// QrType.toIntent() != null (ifNotEmpty; Wi-Fi has none)
export function hasQrIntent(q: QrType): boolean {
  return q.isComplex() && q.kind !== QR_WIFI && !q.isEmpty();
}

// startActivity(qrInfo.intent): the matching system app
export async function openQrIntent(q: QrType): Promise<void> {
  try {
    const c = ctx();
    switch (q.kind) {
      case QR_PHONE:
        // ACTION_DIAL: the dialer with the number, nothing is called
        await call.makeCall(q.raw.replace(/^tel:/i, ''));
        break;
      case QR_SMS: {
        const number = q.phoneNumber.replace(/^smsto:/i, '').replace(/^sms:/i, '');
        const want: Want = {
          bundleName: 'com.ohos.mms',
          abilityName: 'com.ohos.mms.MainAbility',
          parameters: {
            contactObjects: JSON.stringify([{ contactsName: '', telephone: number }]),
            pageFlag: 'conversation',
            content: q.message
          }
        };
        await c.startAbility(want);
        break;
      }
      case QR_EMAIL:
      case QR_GEO: {
        // ACTION_SENDTO / ACTION_VIEW with the raw content as the uri
        const want: Want = { action: 'ohos.want.action.viewData', uri: q.raw };
        await c.startAbility(want);
        break;
      }
      case QR_CONTACT: {
        const ct: contact.Contact = {
          name: {
            fullName: q.name.formattedName,
            givenName: q.name.first,
            middleName: q.name.middle,
            familyName: q.name.last,
            namePrefix: q.name.prefix,
            nameSuffix: q.name.suffix,
            givenNamePhonetic: q.name.pronunciation
          },
          organization: { name: q.organization, title: q.title },
          phoneNumbers: q.phones.map((p: QrPhone): contact.PhoneNumber => ({ phoneNumber: p.number })),
          emails: q.emails.map((e: QrEmailAddr): contact.Email => ({ email: e.address })),
          postalAddresses: q.addresses.map((a: QrAddress): contact.PostalAddress => ({
            postalAddress: a.addressLines.join(' ')
          })),
          websites: q.urls.map((u: string): contact.Website => ({ website: u }))
        };
        await contact.addContactViaUI(c, ct);
        break;
      }
      case QR_CALENDAR: {
        const mgr = calendarManager.getCalendarManager(c);
        const ev: calendarManager.Event = {
          type: calendarManager.EventType.NORMAL,
          title: q.summary,
          description: q.description,
          location: { location: q.location },
          startTime: (q.start ?? new Date()).getTime(),
          endTime: (q.end ?? new Date()).getTime()
        };
        await mgr.editEvent(ev);
        break;
      }
      default:
        break;
    }
  } catch (e) {
    showFailureToast((e as BusinessError).message ?? `${e}`);
  }
}

@ComponentV2
export struct QrTypeInfoItem {
  @Param qrType: QrType = QrType.of('plain');
  colors: ColorScheme = appSettings.colors;

  copy(text: string): void {
    pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text))
      .then(() => showCopiedToast(tr('copied')));
  }

  build() {
    Column() {
      if (this.qrType.isComplex() && qrInfoEntries(this.qrType).length > 0) {
        Column() {
          Row() {
            IconBox({ name: qrTypeIcon(this.qrType.kind) })
            Text(qrTypeName(this.qrType.kind))
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.colors.onSurface)
              .margin({ left: 12 })
              .layoutWeight(1)
            if (hasQrIntent(this.qrType)) {
              Button({ type: ButtonType.Circle }) {
                AppIcon({ name: 'Rounded.OpenInNew', color: this.colors.onSurface, iconSize: 20 })
              }
              .width(32)
              .height(32)
              .backgroundColor(Color.Transparent)
              .accessibilityText('open')
              .onClick(() => {
                openQrIntent(this.qrType);
              })
            }
          }
          .width('100%')
          .padding(8)

          Column({ space: 4 }) {
            ForEach(qrInfoEntries(this.qrType), (e: InfoEntry, i: number) => {
              Row() {
                AppIcon({ name: e.icon, color: this.colors.onSurface })
                Text(e.text)
                  .fontSize(16)
                  .fontColor(this.colors.onSurface)
                  .layoutWeight(1)
                  .margin({ left: 8 })
                if (e.canCopy) {
                  AppIcon({ name: 'Rounded.ContentCopy', color: this.colors.onSurface, iconSize: 18 })
                    .opacity(0.5)
                    .margin({ left: 16 })
                }
              }
              .width('100%')
              .padding({ left: 12, right: 12, top: 10, bottom: 10 })
              .borderRadius(byIndex(i, qrInfoEntries(this.qrType).length))
              .backgroundColor(this.colors.surface)
              .onClick(() => {
                if (e.canCopy) {
                  this.copy(e.text);
                }
              })
            }, (e: InfoEntry, i: number) => `${i}:${e.icon}:${e.text}:${e.canCopy}`)
          }
          .margin({ top: 8 })
        }
        .width('100%')
        .padding(8)
        .borderRadius(Sh.sRadius(Sh.corner(20)))
        .border(Sh.sBorder(containerBorder(this.colors)))
        .backgroundColor(Sh.sBg(this.colors.surfaceContainerLow))
        .drawModifier(Sh.shaped(Sh.corner(20), this.colors.surfaceContainerLow, containerBorder(this.colors)))
        .margin({ bottom: 8 })
        .transition(TransitionEffect.OPACITY.animation({ duration: motion(150) }))
      }
    }
    .width('100%')
  }
}
