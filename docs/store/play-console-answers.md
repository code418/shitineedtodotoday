# Draft answers for Play Console

Check these against the forms when filling them in: Google changes the wording.

## App content

| Section | Answer |
|---|---|
| Ads | No ads |
| App access | All functionality is available without special access. The app opens as a guest; an account is optional |
| Target audience | 18 and over (suggested, because of the optional strong language) |
| Government, financial, health, news | None |
| Advertising ID | Not used. The permission is removed from the manifest |

## Content rating questionnaire

Category: utility / productivity. Answer **yes** to profanity or crude humour:
an optional setting, off by default, swaps the app's wording for one with strong
language. Answer no to violence, sexual content, gambling, drugs, user
interaction, location sharing and purchases.

## Data safety

- Collects or shares data: **collects, doesn't share**. Google processes it on
  our behalf as a service provider, which isn't "sharing" on this form.
- Encrypted in transit: **yes**.
- Users can create an account with: **username and password**, and **OAuth**.
- Account deletion URL: `https://sintdt.web.app/delete-account`
- Users can ask for data to be deleted: **yes**.

| Data type | Required or optional | Purpose | Why it's here |
|---|---|---|---|
| Email address | Optional | Account management | Saving an account |
| Name | Optional | Account management, app functionality | Google sign-in; household names |
| User IDs | Required | App functionality, account management | Firebase Auth user id |
| Photos | Not collected | | Google only gives a link to the profile picture |
| Other user-generated content | Required | App functionality | Tasks, history |
| App interactions | Optional | Analytics | Opt-in usage stats |
| Crash logs | Required | Analytics (crash diagnosis) | Crashlytics |
| Diagnostics | Required | Analytics (crash diagnosis) | Crashlytics |
| Device or other IDs | Required | App functionality, analytics | Messaging token, Firebase installation ID |

Approximate location: Analytics can derive a region from the IP address. Google's
own guidance for the Analytics SDK is the reference here; check it before
answering.
