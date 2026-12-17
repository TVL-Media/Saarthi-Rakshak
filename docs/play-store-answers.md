# Google Play: prepared answers (for the owner to enter in Play Console)

The forms are submitted by the account owner. These are the answers the code supports. Check each against the final build before submitting.

## Permission declarations

| Permission | Reason (plain words) |
| --- | --- |
| `PACKAGE_USAGE_STATS` (Usage access) | Parent-approved screen time on a child's phone. Only app name, category and seconds per day are read. The child turns it on in Settings and sees what is shared. |
| `BIND_VPN_SERVICE` (VpnService) | Parent-approved website protection. A local VPN that only answers website-name lookups (DNS) and blocks listed sites. Page content is never read or sent. A notification stays visible while it runs. Play requires the VPN declaration form: select "Parental controls / content filtering". |
| `FOREGROUND_SERVICE_SPECIAL_USE` | Safety engine and the website filter (subtypes are written in the manifest). |
| `FOREGROUND_SERVICE_CAMERA` | During an SOS the user started, takes a few back and front photos for the user's chosen emergency contacts, also when the screen is off. A notification stays visible. Never used outside an SOS. |
| `FOREGROUND_SERVICE_MICROPHONE` (Voice SOS) | **New, must be updated before release.** If the user turns on Voice SOS, the phone listens for their own phrase to start an SOS countdown: during a journey, or all the time if they choose "Always" and confirm. Recognition is offline on the phone; this sound is never saved or sent. A notification stays visible and the user can turn it off at any time. Show the choice and its confirmation in the review video. |
| Location (fine, background), microphone, camera, SMS | Already declared for SOS and journeys. |

## Data safety form (draft)

Collected: approximate and precise location (SOS, journeys, optional child sharing), phone number, app activity limited to app usage time on a child phone, photos and audio (SOS evidence). Shared with: guardians the user chose; the linked parent for a child phone. Encrypted in transit: yes. Deletion: the user can delete their account and data in the app. Not sold. Not used for ads.

## Other forms

- **Families policy / target audience:** the app is for adults and for children **with a linked parent**; decide the target-age answer with the owner and a lawyer before submitting.
- **Sensitive permissions video** for background location and VPN: record the in-app consent screens.
- **Signed bundle:** build with `flutter build appbundle` and the upload keystore (the keystore is never committed).
