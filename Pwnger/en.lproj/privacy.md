# Privacy policy

2 January 2027. Test build.

## In short

The app collects no information about you for us and sends us nothing. It has no accounts, no ads, no analytics and no crash reports, and we have no server that your messages would pass through.

So we do not have your messages, contacts, keys or files. Below it is said what stays on your device, what the people you talk to get and what others may see. "We" means the publisher of this build. If one of the developers runs a mailbox or a bridge personally, they see what any owner of one sees.

## What stays on your device

Messages, contacts, files and the profile are kept in an encrypted database. Your password opens it, and we do not have it. The settings of the app itself, such as its look, the lock and the notifications, are kept next to it unencrypted: there are no names and no messages in them. If you have turned on fingerprint unlock, the password is kept on the device under a key that the system releases only for the fingerprint or another biometric it trusts, such as your face. Android's cloud backup is switched off for the app.

On a phone the database is deleted together with the app. On a computer it stays in your home folder after the program is removed, encrypted, until you delete it yourself; a Snap is the exception, the system removes its data together with the program, but may keep a copy of them for about a month if it was removed without `--purge`. The console keeps the database in the file you have named. If you started over without the password, the former database stays on the device, encrypted, until it is deleted like this or you enter the duress password. Backups and files that you saved yourself stay. What you delete from the database may remain in the device's storage for some time in encrypted form.

A backup you have made yourself is encrypted. Photos and files that you have saved from a chat to the device are kept there without encryption, and looking after them is up to you.

## Data of other people

Messages, names, photos, recordings and locations of other people are kept on your device, and you are in charge of them. Whether you may collect, keep and pass them on, and whether consent is needed for it, is for you to find out, and you are responsible for it.

## What your contacts get

Everything you have sent them. Besides that: your name, the photo with its date, the line about yourself and the time when you changed them; the addresses at which to find you: your address in the Tor network, unless you have chosen delivery through a mailbox only, and that of your mailbox, if there is one; stories, unless you have hidden them from this person; delivery receipts and whether you are online; a mark that you have watched their story.

In a group everything you write there goes to every member, even if you do not know each other. They see the name you have chosen for the group, your key, by which you can be recognised in another group, the addresses at which to find you, and that you are online.

Somebody you know only through a group is not sent the name and photo from your profile, your line about yourself or your stories until you write to them yourself or compare the code with them. They also get a story if you mark them among its viewers yourself.

A channel is read by everyone who has the link, and they can pass it on. A reader sees when the owner of the channel is online. The owner sees that somebody came, when and how much they took, but not who it was. Your program also tells the channel, without a name, that one more person has seen a post, and which reaction you have put on it: the owner and the readers see the numbers, never who it was. In a channel with very few readers the owner may guess. Whoever knows both the address of the channel and that of its owner may in time see whose channel it is.

What a person has already got cannot be taken back. They can save it, take a picture of the screen or pass it on. Disappearing messages and view once do not protect against that. A contact you have deleted may still see that you are online for about a week. If a group or an invitation into one connects you, they may see it all the time that lasts and for about 180 days after, in rare cases longer. The same is true of somebody known only through a group.

## What others see

Your provider sees that you use the Tor network or a bridge, when, and how much you transfer. It is not told whom you talk to or what about. The first Tor relay or the bridge sees your network address. The built-in Snowflake bridge also contacts servers that help it connect. The Tor network does not protect against somebody who sees both ends of a connection and compares the timing.

Messages wait for the recipient in a mailbox if you or the person you write to have connected one: usually for up to 14 days, and stories for up to 24 hours. The mailbox is built so that whoever runs it cannot read them and does not learn your network address from them. But the operator sees when and how much data is put there and taken, when the person it serves is online, how many people write to that person and when, whether that person publishes stories, and when and how often these are fetched. The operator can delay messages, erase them or keep them longer.

Messages are translated on your device, and their text goes nowhere for it. If you download a language for that, its files come from our page on Hugging Face, and each time you choose the way. Through the Tor network, Hugging Face and the last Tor relay before it see that somebody has taken this language, but not your network address. Directly, Hugging Face sees your network address and the language you take, and your internet provider sees that you turn to Hugging Face.

Exchange with devices nearby is switched on by you. While it is on, devices around notice that this app is here, and carry encrypted messages for each other: yours may go through somebody else's device, and theirs through yours. They are encrypted so that whoever carries them cannot read them, but the carrier does see the address of the mailbox or the service they go to and a number that stays the same for one queue or one writer, and can notice that several of them go the same way. A Bluetooth address is often permanent: it can show that this is the same device.

The system sees the text of notifications if you have allowed names and messages in them, and your keyboard sees what you type.

## What the app asks for

The camera, for photos, videos and QR codes. The microphone, for recording. The location, when you send it yourself, once and only to the chat you have chosen; the system of the device finds it. For exchange nearby Android demands the same permission: over Bluetooth on Android 11 and earlier, over Wi-Fi on Android 12 and earlier, although the app does not need your location for it. Notifications and running in the background, so that messages arrive without delay. Bluetooth and Wi-Fi, for exchange nearby. Without a permission only what needs it does not work.

If you open a location you were sent in a map app or a browser, the app or site you choose learns the coordinates and your network address: this no longer goes through Tor. The same goes for a link in a message: the browser opens it directly, and the site learns your network address.

## Access and deletion

You can look at your messages, contacts and profile and delete them, and correct your profile and the names of contacts, yourself, right in the app: we have no copy. "Delete the account" in the settings erases at once everything the app keeps on this device for that profile. A message that was sent cannot be corrected. Deleting them on your device does not erase what others already have. A message you delete in your own channel disappears only from your screen: your device still gives it to the readers until you delete the channel. The app asks you to confirm that you are 16 or older, but does not ask your age and does not know it.

The store or site from which you downloaded the app and the system itself may collect information under their own rules. If you write to us, we get what you have written and the address it came from. We use this only to look into the matter, to answer if needed, to comply with the law or to defend our rights.

## What this policy does not promise

It describes how the app is built. Nobody can promise complete secrecy: data may be disclosed by an error in the program, by somebody with access to the device, by another program on it, by a changed copy of the app or by the person you talk to. There has been no independent security audit yet. What you are responsible for and what the developers are not liable for is said in the terms of use.

## Changes and questions

The app is published by PWN-ALL AUDITING, REVIEWING &TESTING CYBER RISKS CO. L.L.C: https://pwn-all.com/company-details.html. That page also says how to reach its data protection officer. Every client carries the policy it was made with, and the current one is at https://github.com/Pwnger/core/blob/main/PRIVACY.md. Questions about the program can be asked in the issues of the project, https://github.com/Pwnger, but write nothing private there: everyone can read them.

Complaints about a person, a group or a channel, reports of abuse and questions of security are taken at abuse-pwnger@pwn-all.com.
