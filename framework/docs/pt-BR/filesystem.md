# Arquivos

Guarde arquivos no servidor ou na nuvem com o mesmo código. Cada lugar é um disco, e você escolhe o padrão no `.env`.

As units são `Clermont.Storage` e `Clermont.Storage.S3`, que liga o driver `s3` (AWS, MinIO, R2).

## Grave e leia arquivos

```pascal
Storage.Put('invoices/1.txt', 'content');
Content := Storage.Disk('s3').Get('invoices/1.txt');
Path := Storage.PutFile('photos', Upload);  { nome aleatório, extensão tirada do conteúdo }
Link := Storage.TemporaryUrl('invoices/1.txt', Carbon.Now.AddMinutes(5));
```

Estes são os métodos de um disco:

- **Conteúdo**: `Put`, `Get`, `TryGet`, `Json`, `Append`, `Prepend`
- **Arquivos**: `Exists`, `Missing`, `Delete`, `Copy`, `Move`
- **Detalhes**: `Size`, `LastModified`, `MimeType`, `Checksum`, `Path`
- **Pastas**: `Files`, `AllFiles`, `Directories`, `AllDirectories`, `MakeDirectory`, `DeleteDirectory`
- **Envios**: `PutFile`, `PutFileAs`
- **Acesso**: `SetVisibility`, `GetVisibility`, `Url`, `TemporaryUrl`. No S3, também `TemporaryUploadUrl`

`Get` devolve `''` quando o arquivo não existe. Use `TryGet` ou `Exists` para distinguir isso de um arquivo vazio. Com `Throw = True` na configuração do disco, um arquivo que não existe gera `EStorage`, e uma gravação que falha também.

## Segurança

- `../`, `\`, caracteres de controle e links simbólicos dentro do disco sempre geram `EStoragePath`. Já a raiz pode ser um link.
- A gravação local é atômica (arquivo temporário e depois rename). Arquivo privado fica com 0600 e público com 0644.
- `PutFile` nunca confia na extensão que o cliente mandou. Scripts, `.html` e `.svg` viram `.txt`.
- XML continua `.xml`, então não sirva envios de terceiros no mesmo domínio do seu app.

## Entregue arquivos aos clientes

Nenhuma rota entrega `/storage/...` sozinha.

- Para um arquivo só, escreva uma rota sua com `Response.Inline(Storage.Path(Path))`.
- Para muitos arquivos, deixe com o nginx.
- `TemporaryUrl` no disco local é assinada com a `APP_KEY`. A sua rota `/storage/{path}` confere com `TLocalDisk.CheckTemporaryUrl(Path, Expires, Signature)`.

## Configuração

Defina no `.env`:

- Geral: `FILESYSTEM_DISK`, `STORAGE_PATH`, `APP_URL`
- S3: `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_DEFAULT_REGION`, `AWS_BUCKET`, `AWS_URL`, `AWS_ENDPOINT`, `AWS_USE_PATH_STYLE_ENDPOINT`

## Teste seus arquivos

`Storage.Fake` troca o disco por uma pasta temporária vazia. Depois confira com `AssertExists` e `AssertMissing`.
