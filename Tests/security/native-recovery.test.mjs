import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const read = p => readFileSync(new URL('../../'+p,import.meta.url),'utf8');
test('native UI error consumers avoid unchecked exception descriptions',()=>{
 for (const path of ['Sources/MeetingFlow/UI/Settings/HistoryDataView.swift','Sources/MeetingFlow/UI/Components/MeetingTopUpStrip.swift']) {
  const s=read(path);assert.doesNotMatch(s,/(?:deleteAccountError|phase)\s*=.*error\.localizedDescription/);
 }
 const s=read('windows/MeetingFlow.WinUI/ViewModels/SettingsViewModel.cs');
 assert.doesNotMatch(s,/(?:PromoMessage\s*=|return\s*\(false,)\s*ex\.Message/);
 assert.match(s,/BillingMessage = ErrorPresentation.Message/);
 assert.match(s,/response|RetryOfflineModelCommand/);
});
test('native account deletion never exposes diagnostic details or claims unconfirmed rollback',()=>{
 for(const p of ['Sources/MeetingFlow/Services/Auth/SupabaseService.swift','windows/MeetingFlow.WinUI/Services/Infrastructure/AccountDeletionException.cs','windows/MeetingFlow.WinUI/Views/SettingsWindow.Account.cs']) {
  const s=read(p);assert.doesNotMatch(s,/Nothing was removed/);
  assert.match(s,/Check your account before trying again/);
 }
});
test('model recovery is visible in all native audio modes, not just the local model selector',()=>{
 const mac=read('Sources/MeetingFlow/UI/Settings/AudioModelSettingsView.swift');
 assert.ok(mac.indexOf('ModelRecoveryNotice()')<mac.indexOf('activeRoutingMode == .localPrivacy'));
 const win=read('windows/MeetingFlow.WinUI/Views/SettingsWindow.xaml');
 assert.match(win,/ViewModel\.OfflineModel\.Message/);assert.match(win,/ViewModel\.OfflineModel\.RetryCommand/);
 assert.match(win,/RetrySavingHistoryCommand/);assert.match(win,/ViewModel.BillingMessage/);
});
test('offline setup validates before calling the native model runtime',()=>{
 const s=read('windows/MeetingFlow.WinUI/Services/Audio/WhisperService.cs');
 assert.ok(s.indexOf('OfflineModelResources.Validate')<s.indexOf('WhisperFactory.FromPath'));
 assert.match(s,/Avx2.IsSupported/);assert.match(s,/Fma.IsSupported/);assert.match(s,/CpuId\(1, 0\)/);
 assert.match(s,/bytesRead != totalBytes/);
 const mac=read('Sources/MeetingFlow/Services/STT/WhisperEngine.swift');
 assert.ok(mac.indexOf('OfflineModelResources.validate')<mac.indexOf('WhisperKit.download'));
 assert.match(mac,/guard self.loadTask == task/);
});

test('offline transcription recovery has no contact-support control or copy on either platform',()=>{
 const mac = read('Sources/MeetingFlow/UI/Components/ModelRecoveryNotice.swift');
 const copy = read('Sources/MeetingFlow/Core/Models/RecoveryError.swift');
 assert.doesNotMatch(mac,/contact|support|meetingflow\.app\/contact/i);
 assert.doesNotMatch(copy,/contact support/i);
 assert.match(mac,/Retry setup/);
 assert.match(mac,/Download again/);
 const win = read('windows/MeetingFlow.WinUI/Views/SettingsWindow.xaml');
 const start = win.indexOf('x:Name="OfflineModelRecoveryCard"');
 assert.ok(start >= 0);
 const section = win.slice(start,win.indexOf('<controls:ModernSettingsSection',start));
 assert.doesNotMatch(section,/contact|support|HyperlinkButton/i);
 assert.match(section,/ViewModel\.OfflineModel\.RetryCommand/);
 assert.doesNotMatch(read('windows/MeetingFlow.WinUI/Services/Infrastructure/OfflineModelResources.cs'),/contact support/i);
});
test('account restrictions expose support links only for the restricted-account case',()=>{
 const macAuth=read('Sources/MeetingFlow/UI/Auth/AuthFormCard.swift');
 const macPolicy=read('Sources/MeetingFlow/Core/Models/ErrorPresentation.swift');
 const winAuth=read('windows/MeetingFlow.WinUI/Controls/AuthFormView.xaml');
 const winPolicy=read('windows/MeetingFlow.WinUI/ViewModels/AuthViewModel.cs');
 const winDeletion=read('windows/MeetingFlow.WinUI/Views/SettingsWindow.Account.cs');
 assert.match(macAuth,/if canContactSupport[\s\S]*Link\("Contact support"/);
 assert.match(macPolicy,/user_banned/);
 assert.match(winAuth,/ViewModel\.ShowSupportAction/);
 assert.match(winPolicy,/ShowSupportAction = exception\.Message\.Contains\("user_banned"/);
 assert.match(winDeletion,/PrimaryButtonText = "Contact support"/);
});
