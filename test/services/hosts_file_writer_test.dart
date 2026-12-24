import 'package:flutter_test/flutter_test.dart';
import 'package:hosteditor/models/host.dart';
import 'package:hosteditor/services/hosts_file_writer.dart';

void main() {
  test('writes only the domains that are on', () {
    expect(
      HostsFileWriter.render(const [
        Host.local(id: 1, hostname: 'a.test', active: true),
        Host.local(id: 2, hostname: 'b.test'),
        Host.remote(id: 3, hostname: 'c.test', target: '10.0.0.2', active: true),
        Host.remote(id: 4, hostname: 'd.test', target: '::1', active: true),
      ]),
      '127.0.0.1\ta.test\n10.0.0.2\tc.test\n::1\td.test\n',
    );
    expect(HostsFileWriter.render(const []), '');
  });

  test('finds leftover rules between the markers only', () {
    const file = '127.0.0.1 localhost\n# BEGIN hosteditor, x\n1.2.3.4\ta.test\n# END hosteditor\n5.6.7.8 b.test\n';
    expect(HostsFileWriter.managedRules(file), '1.2.3.4\ta.test');
    expect(HostsFileWriter.managedRules('# BEGIN hosteditor\n# END hosteditor\n'), '');
    expect(HostsFileWriter.managedRules('127.0.0.1 localhost\n'), '');
  });
}
