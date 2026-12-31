# File storage

Save files on the server or in the cloud with the same code. Each place is a disk, and you choose the default one in `.env`.

The units are `Clermont.Storage` and `Clermont.Storage.S3`, which turns on the `s3` driver (AWS, MinIO, R2).

## Save and read files

```pascal
Storage.Put('invoices/1.txt', 'content');
Content := Storage.Disk('s3').Get('invoices/1.txt');
Path := Storage.PutFile('photos', Upload);  { random name, extension taken from the content }
Link := Storage.TemporaryUrl('invoices/1.txt', Carbon.Now.AddMinutes(5));
```

These are the methods of a disk:

- **Content**: `Put`, `Get`, `TryGet`, `Json`, `Append`, `Prepend`
- **Files**: `Exists`, `Missing`, `Delete`, `Copy`, `Move`
- **Details**: `Size`, `LastModified`, `MimeType`, `Checksum`, `Path`
- **Folders**: `Files`, `AllFiles`, `Directories`, `AllDirectories`, `MakeDirectory`, `DeleteDirectory`
- **Uploads**: `PutFile`, `PutFileAs`
- **Access**: `SetVisibility`, `GetVisibility`, `Url`, `TemporaryUrl`. On S3, also `TemporaryUploadUrl`

`Get` returns `''` when the file doesn't exist. Use `TryGet` or `Exists` to tell that apart from an empty file. With `Throw = True` in the disk settings, a missing file raises `EStorage`, and so does a failed write.

## Safety

- `../`, `\`, control characters and symbolic links inside the disk always raise `EStoragePath`. The root itself can be a link.
- Local writes are atomic (temporary file, then rename). Private files get mode 0600 and public ones 0644.
- `PutFile` never trusts the extension the client sent. Scripts, `.html` and `.svg` become `.txt`.
- XML stays `.xml`, so don't serve uploads from third parties on the same domain as your app.

## Serve files to clients

No route serves `/storage/...` on its own.

- For a single file, write your own route with `Response.Inline(Storage.Path(Path))`.
- For many files, let nginx do it.
- `TemporaryUrl` on the local disk is signed with `APP_KEY`. Your `/storage/{path}` route checks it with `TLocalDisk.CheckTemporaryUrl(Path, Expires, Signature)`.

## Settings

Set these in `.env`:

- General: `FILESYSTEM_DISK`, `STORAGE_PATH`, `APP_URL`
- S3: `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_DEFAULT_REGION`, `AWS_BUCKET`, `AWS_URL`, `AWS_ENDPOINT`, `AWS_USE_PATH_STYLE_ENDPOINT`

## Test your files

`Storage.Fake` replaces the disk with an empty temporary folder. Then check it with `AssertExists` and `AssertMissing`.
