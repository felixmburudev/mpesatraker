# PesaTrack

An Android-first Flutter expense tracker concept focused on M-Pesa transaction SMS.

## Run

Install Flutter and Android tooling, then run `flutter pub get` and `flutter run` from this folder.

Tap **Connect SMS** to request Android's SMS permission and scan up to 300 recent inbox messages. Parsing currently uses broad M-Pesa/Safaricom and transaction-text matching; sender names and message formats should be configured against the exact alerts you want to include. The dashboard currently includes sample figures so the layout is visible before SMS is connected.

SMS permission is sensitive and distribution through Google Play can be restricted. Keep the SMS purpose clear to users and check current Play policy before publishing. This prototype reads SMS only after the user taps Connect SMS; it does not request notification access or upload message contents.
