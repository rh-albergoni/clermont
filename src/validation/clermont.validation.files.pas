{ Type and dimensions of uploaded files, read from the content (never from the name or from what the client declared). }
unit Clermont.Validation.Files;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Clermont.Unicode;

{ image/png, application/pdf, text/plain...; application/octet-stream if not recognized }
function DetectMime(const Content: string): string;
{ does the extension (without the dot) match the detected type? csv, md, log... are fine for plain text }
function ExtensionMatches(const Ext, Mime: string): Boolean;
{ PNG, JPEG, GIF, WebP and BMP }
function ImageSize(const Content: string; out Width, Height: Int64): Boolean;

implementation

function StartsAt(const Text: string; Offset: SizeInt; const Part: string): Boolean;
begin
  Result := (Length(Text) - Offset >= Length(Part)) and (CompareByte((PChar(Text) + Offset)^, Pointer(Part)^, Length(Part)) = 0);
end;

{ searches only the first Limit bytes }
function Contains(const Text, Part: string; Limit: SizeInt = MaxInt): Boolean;
begin
  if Limit < Length(Text) then Result := Pos(Part, Copy(Text, 1, Limit)) > 0
  else Result := Pos(Part, Text) > 0;
end;

function ZipKind(const Text: string): string;
begin
  Result := 'application/zip';
  { ODF and EPUB carry the type in the first file, uncompressed }
  if StartsAt(Text, 30, 'mimetypeapplication/') then
  begin
    if StartsAt(Text, 38, 'application/vnd.oasis.opendocument.text') then Exit('application/vnd.oasis.opendocument.text');
    if StartsAt(Text, 38, 'application/vnd.oasis.opendocument.spreadsheet') then
      Exit('application/vnd.oasis.opendocument.spreadsheet');
    if StartsAt(Text, 38, 'application/vnd.oasis.opendocument.presentation') then
      Exit('application/vnd.oasis.opendocument.presentation');
    if StartsAt(Text, 38, 'application/epub+zip') then Exit('application/epub+zip');
  end;
  if Contains(Text, '[Content_Types].xml') then
  begin
    if Contains(Text, 'word/') then Exit('application/vnd.openxmlformats-officedocument.wordprocessingml.document');
    if Contains(Text, 'xl/') then Exit('application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    if Contains(Text, 'ppt/') then Exit('application/vnd.openxmlformats-officedocument.presentationml.presentation');
  end;
  if Contains(Text, 'META-INF/MANIFEST.MF', 4096) then Result := 'application/java-archive';
end;

function OleKind(const Text: string): string;
begin
  { stream names in UTF-16 }
  if Contains(Text, 'W'#0'o'#0'r'#0'd'#0'D'#0'o'#0'c'#0'u'#0'm'#0'e'#0'n'#0't'#0) then Exit('application/msword');
  if Contains(Text, 'W'#0'o'#0'r'#0'k'#0'b'#0'o'#0'o'#0'k'#0) then Exit('application/vnd.ms-excel');
  if Contains(Text, 'P'#0'o'#0'w'#0'e'#0'r'#0'P'#0'o'#0'i'#0'n'#0't'#0) then Exit('application/vnd.ms-powerpoint');
  Result := 'application/x-ole-storage';
end;

function TextKind(const Text: string): string;
var
  Head: string;
  Character: Char;
begin
  { control bytes: not text }
  for Character in Text do
    if Character in [#0..#8, #11, #14..#26, #28..#31, #127] then Exit('application/octet-stream');
  Head := LowerCase(TrimLeft(Copy(Text, 1, 4096)));
  if StartsAt(Head, 0, #$EF#$BB#$BF) then Delete(Head, 1, 3);
  if Contains(Head, '<?php') then Exit('text/x-php');
  if StartsAt(Head, 0, '#!') then Exit('text/x-shellscript');
  if Contains(Head, '<svg') then Exit('image/svg+xml');
  if StartsAt(Head, 0, '<!doctype html') or Contains(Head, '<html') or Contains(Head, '<script') then Exit('text/html');
  if StartsAt(Head, 0, '<?xml') then Exit('text/xml');
  if StartsAt(Head, 0, '{\rtf') then Exit('text/rtf');
  Result := 'text/plain';
end;

function IsoKind(const Text: string): string;
var
  Brand: string;
begin
  Brand := Copy(Text, 9, 4);
  case Brand of
    'avif', 'avis': Result := 'image/avif';
    'heic', 'heix', 'hevc', 'hevx', 'heim', 'heis': Result := 'image/heic';
    'mif1', 'msf1': Result := 'image/heif';
    'qt  ': Result := 'video/quicktime';
    'M4A ', 'M4B ': Result := 'audio/x-m4a';
    '3gp4', '3gp5', '3gp6': Result := 'video/3gpp';
  else
    Result := 'video/mp4';
  end;
end;

function DetectMime(const Content: string): string;
begin
  if Content = '' then Exit('application/x-empty');
  case Content[1] of
    #$89: if StartsAt(Content, 0, #$89'PNG'#13#10#26#10) then Exit('image/png');
    #$FF:
      begin
        if StartsAt(Content, 0, #$FF#$D8#$FF) then Exit('image/jpeg');
        if (Length(Content) > 1) and (Content[2] in [#$FB, #$F3, #$F2, #$FA]) then Exit('audio/mpeg');
        if (Length(Content) > 1) and (Content[2] in [#$F1, #$F9]) then Exit('audio/x-hx-aac-adts');
      end;
    'G': if StartsAt(Content, 0, 'GIF87a') or StartsAt(Content, 0, 'GIF89a') then Exit('image/gif');
    'B':
      begin
        if StartsAt(Content, 0, 'BM') and (Length(Content) >= 26) and StartsAt(Content, 6, #0#0#0#0) then Exit('image/bmp');
        if StartsAt(Content, 0, 'BZh') then Exit('application/x-bzip2');
      end;
    'R':
      begin
        if StartsAt(Content, 0, 'RIFF') then
        begin
          if StartsAt(Content, 8, 'WEBP') then Exit('image/webp');
          if StartsAt(Content, 8, 'WAVE') then Exit('audio/x-wav');
          if StartsAt(Content, 8, 'AVI ') then Exit('video/x-msvideo');
        end;
        if StartsAt(Content, 0, 'Rar!'#26#7) then Exit('application/x-rar');
      end;
    '%': if StartsAt(Content, 0, '%PDF-') then Exit('application/pdf') else if StartsAt(Content, 0, '%!PS') then
      Exit('application/postscript');
    'P': if StartsAt(Content, 0, 'PK'#3#4) or StartsAt(Content, 0, 'PK'#5#6) then Exit(ZipKind(Content));
    #$D0: if StartsAt(Content, 0, #$D0#$CF#$11#$E0#$A1#$B1#$1A#$E1) then Exit(OleKind(Content));
    #$1F: if StartsAt(Content, 0, #$1F#$8B) then Exit('application/gzip');
    '7': if StartsAt(Content, 0, '7z'#$BC#$AF#$27#$1C) then Exit('application/x-7z-compressed');
    'I':
      begin
        if StartsAt(Content, 0, 'ID3') then Exit('audio/mpeg');
        if StartsAt(Content, 0, 'II*'#0) then Exit('image/tiff');
      end;
    'M':
      begin
        if StartsAt(Content, 0, 'MM'#0'*') then Exit('image/tiff');
        if StartsAt(Content, 0, 'MZ') and Contains(Content, 'PE'#0#0, 4096) then Exit('application/vnd.microsoft.portable-executable');
      end;
    #$7F: if StartsAt(Content, 0, #$7F'ELF') then Exit('application/x-executable');
    'O': if StartsAt(Content, 0, 'OggS') then
      if Contains(Content, #$80'theora', 256) then Exit('video/ogg') else Exit('audio/ogg');
    'f': if StartsAt(Content, 0, 'fLaC') then Exit('audio/flac');
    '8': if StartsAt(Content, 0, '8BPS') then Exit('image/vnd.adobe.photoshop');
    'w':
      begin
        if StartsAt(Content, 0, 'wOFF') then Exit('font/woff');
        if StartsAt(Content, 0, 'wOF2') then Exit('font/woff2');
      end;
    #$1A: if StartsAt(Content, 0, #$1A#$45#$DF#$A3) then
      if Contains(Content, 'webm', 256) then Exit('video/webm') else Exit('video/x-matroska');
    #0:
      begin
        if StartsAt(Content, 0, #0#0#1#0) then Exit('image/vnd.microsoft.icon');
        if StartsAt(Content, 0, #0#0#1#$BA) or StartsAt(Content, 0, #0#0#1#$B3) then Exit('video/mpeg');
        if StartsAt(Content, 0, #0#1#0#0#0) then Exit('font/sfnt');
        if StartsAt(Content, 4, 'ftyp') then Exit(IsoKind(Content));
      end;
  end;
  if StartsAt(Content, 257, 'ustar') then Exit('application/x-tar');
  Result := TextKind(Content);
end;

function ExtensionMatches(const Ext, Mime: string): Boolean;
begin
  case Mime of
    'image/jpeg': Result := (Ext = 'jpg') or (Ext = 'jpeg') or (Ext = 'jpe');
    'image/png': Result := Ext = 'png';
    'image/gif': Result := Ext = 'gif';
    'image/bmp': Result := Ext = 'bmp';
    'image/webp': Result := Ext = 'webp';
    'image/avif': Result := Ext = 'avif';
    'image/heic': Result := (Ext = 'heic') or (Ext = 'heif');
    'image/heif': Result := (Ext = 'heif') or (Ext = 'heic');
    'image/svg+xml': Result := (Ext = 'svg') or (Ext = 'svgz');
    'image/tiff': Result := (Ext = 'tiff') or (Ext = 'tif');
    'image/vnd.microsoft.icon': Result := Ext = 'ico';
    'image/vnd.adobe.photoshop': Result := Ext = 'psd';
    'application/pdf': Result := Ext = 'pdf';
    'application/postscript': Result := (Ext = 'ps') or (Ext = 'eps') or (Ext = 'ai');
    'application/zip': Result := Ext = 'zip';
    'application/java-archive': Result := Ext = 'jar';
    'application/epub+zip': Result := Ext = 'epub';
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document': Result := Ext = 'docx';
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet': Result := Ext = 'xlsx';
    'application/vnd.openxmlformats-officedocument.presentationml.presentation': Result := Ext = 'pptx';
    'application/vnd.oasis.opendocument.text': Result := Ext = 'odt';
    'application/vnd.oasis.opendocument.spreadsheet': Result := Ext = 'ods';
    'application/vnd.oasis.opendocument.presentation': Result := Ext = 'odp';
    'application/msword': Result := Ext = 'doc';
    'application/vnd.ms-excel': Result := Ext = 'xls';
    'application/vnd.ms-powerpoint': Result := Ext = 'ppt';
    'application/gzip': Result := (Ext = 'gz') or (Ext = 'tgz');
    'application/x-bzip2': Result := Ext = 'bz2';
    'application/x-7z-compressed': Result := Ext = '7z';
    'application/x-rar': Result := Ext = 'rar';
    'application/x-tar': Result := Ext = 'tar';
    'application/vnd.microsoft.portable-executable': Result := (Ext = 'exe') or (Ext = 'dll');
    'audio/mpeg': Result := Ext = 'mp3';
    'audio/x-hx-aac-adts': Result := Ext = 'aac';
    'audio/x-wav': Result := Ext = 'wav';
    'audio/ogg': Result := (Ext = 'ogg') or (Ext = 'oga') or (Ext = 'opus');
    'audio/flac': Result := Ext = 'flac';
    'audio/x-m4a': Result := Ext = 'm4a';
    'video/mp4': Result := (Ext = 'mp4') or (Ext = 'm4v');
    'video/3gpp': Result := Ext = '3gp';
    'video/quicktime': Result := (Ext = 'mov') or (Ext = 'qt');
    'video/webm': Result := Ext = 'webm';
    'video/x-matroska': Result := Ext = 'mkv';
    'video/x-msvideo': Result := Ext = 'avi';
    'video/mpeg': Result := (Ext = 'mpeg') or (Ext = 'mpg');
    'video/ogg': Result := Ext = 'ogv';
    'font/woff': Result := Ext = 'woff';
    'font/woff2': Result := Ext = 'woff2';
    'font/sfnt': Result := (Ext = 'ttf') or (Ext = 'otf');
    'text/html': Result := (Ext = 'html') or (Ext = 'htm');
    'text/xml': Result := Ext = 'xml';
    'text/rtf': Result := Ext = 'rtf';
    'text/x-php': Result := Ext = 'php';
    'text/x-shellscript': Result := Ext = 'sh';
    'text/plain':
      Result := (Ext = 'txt') or (Ext = 'csv') or (Ext = 'tsv') or (Ext = 'json') or (Ext = 'md') or (Ext = 'log') or
        (Ext = 'css') or (Ext = 'ini') or (Ext = 'yaml') or (Ext = 'yml') or (Ext = 'sql') or (Ext = 'ofx') or (Ext = 'ret') or
        (Ext = 'rem');
  else
    Result := False;
  end;
end;

function Big16(Cursor: PByte): Int64;
begin
  Result := Cursor[0] shl 8 or Cursor[1];
end;

function Little(Cursor: PByte; Count: Integer): Int64;
var
  I: Integer;
begin
  Result := 0;
  for I := Count - 1 downto 0 do Result := Result shl 8 or Cursor[I];
end;

function JpegSize(Cursor: PByte; Len: SizeInt; out Width, Height: Int64): Boolean;
var
  Index, Size: SizeInt;
begin
  Result := False;
  Index := 2;
  while Index + 9 < Len do
  begin
    if Cursor[Index] <> $FF then Exit;
    case Cursor[Index + 1] of
      $FF: begin Inc(Index); Continue; end;            { padding }
      $01, $D0..$D8: begin Inc(Index, 2); Continue; end; { no size }
      $D9, $DA: Exit;                              { ended before giving the size }
      $C0..$C3, $C5..$C7, $C9..$CB, $CD..$CF:
        begin
          Height := Big16(Cursor + Index + 5);
          Width := Big16(Cursor + Index + 7);
          Exit((Width > 0) and (Height > 0));
        end;
    end;
    Size := Big16(Cursor + Index + 2);
    if Size < 2 then Exit;
    Inc(Index, Size + 2);
  end;
end;

function ImageSize(const Content: string; out Width, Height: Int64): Boolean;
var
  Cursor: PByte;
  Len: SizeInt;
  Value: Int64;
begin
  Result := False;
  Width := 0;
  Height := 0;
  Cursor := PByte(PChar(Content));
  Len := Length(Content);
  if StartsAt(Content, 0, #$89'PNG'#13#10#26#10) then
  begin
    if (Len < 24) or not StartsAt(Content, 12, 'IHDR') then Exit;
    Width := Big16(Cursor + 16) shl 16 or Big16(Cursor + 18);
    Height := Big16(Cursor + 20) shl 16 or Big16(Cursor + 22);
  end
  else if StartsAt(Content, 0, 'GIF8') then
  begin
    if Len < 10 then Exit;
    Width := Little(Cursor + 6, 2);
    Height := Little(Cursor + 8, 2);
  end
  else if StartsAt(Content, 0, #$FF#$D8#$FF) then
    Exit(JpegSize(Cursor, Len, Width, Height))
  else if StartsAt(Content, 0, 'BM') then
  begin
    if Len < 26 then Exit;
    if Little(Cursor + 14, 4) = 12 then
    begin
      Width := Little(Cursor + 18, 2);
      Height := Little(Cursor + 20, 2);
    end
    else
    begin
      Width := Little(Cursor + 18, 4);
      Height := Little(Cursor + 22, 4);
      { negative height = top to bottom }
      if Height > MaxInt then Height := $100000000 - Height;
    end;
  end
  else if StartsAt(Content, 0, 'RIFF') and StartsAt(Content, 8, 'WEBP') then
  begin
    if Len < 30 then Exit;
    if StartsAt(Content, 12, 'VP8X') then
    begin
      Width := Little(Cursor + 24, 3) + 1;
      Height := Little(Cursor + 27, 3) + 1;
    end
    else if StartsAt(Content, 12, 'VP8L') and (Cursor[20] = $2F) then
    begin
      Value := Little(Cursor + 21, 4);
      Width := (Value and $3FFF) + 1;
      Height := ((Value shr 14) and $3FFF) + 1;
    end
    else if StartsAt(Content, 12, 'VP8 ') and StartsAt(Content, 23, #$9D#$01#$2A) then
    begin
      Width := Little(Cursor + 26, 2) and $3FFF;
      Height := Little(Cursor + 28, 2) and $3FFF;
    end;
  end;
  Result := (Width > 0) and (Height > 0);
end;

end.
