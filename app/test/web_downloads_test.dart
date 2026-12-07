import 'package:clei_mobile/core/web_downloads.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const url = 'http://127.0.0.1:4321/api/backup?id=1';
  String cd(String d) => downloadName(url, disposition: d);

  test('nome mandado pelo servidor', () {
    expect(cd('attachment; filename="backup.tar.gz"'), 'backup.tar.gz');
    expect(cd('attachment; filename=backup.zip; size=10'), 'backup.zip');
    expect(cd("attachment; filename=\"x.pdf\"; filename*=UTF-8''relat%C3%B3rio%20final.pdf"), 'relatório final.pdf');
    expect(cd(r'attachment; filename="a \"b\".txt"'), 'a _b_.txt');
    expect(cd('attachment; filename="relatÃ³rio.pdf"'), 'relatório.pdf'); // UTF-8 lido como Latin-1
    expect(cd('attachment; filename="100% certo.txt"'), '100% certo.txt');
    expect(cd('attachment; filename="a+b.txt"'), 'a+b.txt');
  });

  test('sem nome do servidor: link, endereço e tipo', () {
    expect(downloadName(url, hint: 'config.json'), 'config.json');
    expect(downloadName(url, disposition: 'attachment; filename="s.txt"', hint: 'h.txt'), 's.txt');
    expect(downloadName('https://x.com/a/Meu%20Filme.mkv?t=1'), 'Meu Filme.mkv');
    expect(downloadName(url, ext: 'zip'), 'backup.zip');
    expect(downloadName('http://x.com/', ext: 'pdf'), 'download.pdf');
    expect(downloadName('blob:http://127.0.0.1/8d2f-11', ext: 'json'), 'download.json');
    expect(downloadName('data:text/plain;base64,YQ==', ext: 'txt'), 'download.txt');
  });

  test('nome perigoso vira só um nome de arquivo', () {
    expect(cd('attachment; filename="../../etc/passwd"'), 'passwd');
    expect(cd("attachment; filename*=UTF-8''..%2F..%2Fx.sh"), 'x.sh');
    expect(cleanFileName(r'C:\a\b.txt'), 'b.txt');
    expect(cleanFileName('.nomedia'), 'nomedia');
    expect(cleanFileName('foto\u202egpj.apk'), 'fotogpj.apk');
    final long = cleanFileName('${'é' * 300}.tar');
    expect(long.length, 120);
    expect(long, endsWith('.tar'));
  });
}
