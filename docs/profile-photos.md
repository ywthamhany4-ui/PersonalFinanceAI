# Local profile photos

Profile photos are stored only on the device, under the application's support
directory in `profile_photos`. The filename is derived from the current
Firebase UID. The finance database is not used for photos.

The profile screen offers gallery and camera selection, a preview, replacement
and removal. Images are resized by the picker to a maximum of 512 by 512
pixels and validated for type and a 5 MiB size limit before saving.

Photos persist across app restarts on the same installation. Missing or
unreadable images show the default avatar. Switching accounts selects the
corresponding local file. No photo or image URL is sent to Firebase Storage
or the backend.

Previously uploaded photos are not downloaded or deleted by this change.
Users with only a remote photo can select a local image again. Photos do not
sync between devices and may be unavailable after app storage is removed.
