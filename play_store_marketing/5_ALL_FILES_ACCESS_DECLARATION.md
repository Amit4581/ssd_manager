# Play Console: All files access permission declaration

Play Console > App content > Sensitive app permissions > All files access.

### All files access (feature, 500 max)
```
SSD Manager is a file manager. Users browse, open, copy, move, rename, compress and delete any file or folder in the phone's shared storage (Download, DCIM, Documents and all other folders, every file type), see what uses their storage, and copy files between the phone and external NTFS/USB drives. Managing all files on the device is the core purpose of the app, matching the permitted use "File managers".
```

### Usage
Tick only: **Core functionality**

### Technical reason (500 max)
```
As a file manager, the app must show and manage every file in shared storage in one folder tree, of every type (APK, ZIP, PDF, documents, unknown types), not only media. MediaStore exposes only media and the app's own files. The Storage Access Framework cannot grant the storage root or the Download folder and needs a separate grant per folder, so users could not browse, search, find duplicates or move files between folders. Files are never uploaded.
```

### Video instructions
A 20 to 30 second screen recording, uploaded to YouTube as **Unlisted**, link pasted here. Show, in order:
1. Opening SSD Manager for the first time and the "All files access" explanation screen
2. Turning on "Allow access to manage all files" in Android settings
3. Browsing Internal storage > Download and opening a non-media file (PDF or ZIP)
4. Long-press a file > Copy, then paste it into another folder
5. (Optional) Home > Clean up showing large files

Add captions such as "File manager: browse and manage all files".
