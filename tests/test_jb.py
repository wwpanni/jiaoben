"""Exercise jb against regular files only; never write the host's sysctls."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / 'jb.sh'


class InstallerTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.work = self.root / '安装 目录'
        self.work.mkdir()
        self.dest = self.work / 'jb'
        self.bin_dir = self.root / 'bin'
        self.entry = self.bin_dir / 'jb'
        self.env = dict(os.environ, PATH=f'{self.bin_dir}:{os.environ["PATH"]}')
        self.download = self.root / 'download'
        self.download.write_bytes(SCRIPT.read_bytes())
        # Run the real installer with a local curl fixture and an isolated bin directory.
        installer = SCRIPT.with_name('install.sh').read_text()
        installer = installer.replace('bin_dir=/usr/local/bin', 'bin_dir="$fixture/bin"')
        installer = installer.replace('(( EUID == 0 ))', 'true')
        self.assertNotIn('/usr/local/bin', installer)
        self.installer = r'''
            curl() {
                [[ ${@: -3:1} == https://raw.githubusercontent.com/wwpanni/jiaoben/main/jb.sh ]] || return 22
                [[ ${@: -2:1} == -o ]] || return 2
                cp -- "$fixture/download" "${@: -1}"
            }
            fixture=$1
        ''' + installer

    def install(self, cwd=None):
        return subprocess.run(['bash', '-c', self.installer, 'test', self.root], stdin=subprocess.DEVNULL,
                              cwd=cwd or self.work, capture_output=True, text=True, timeout=5)

    def prepare_uninstall(self):
        # Only the test copy can uninstall without root; it cannot access the real global entry.
        script = SCRIPT.read_text().replace('jb_entry=/usr/local/bin/jb', 'jb_entry="$TEST_ENTRY"')
        self.assertNotIn('/usr/local/bin', script)
        self.env['TEST_ENTRY'] = str(self.entry)
        self.download.write_text(script.replace('(( EUID == 0 ))', 'true'))

    def menu(self, path, keys='9\ny\n'):
        if path == 'jb':
            self.assertTrue(self.entry.is_file() and os.access(self.entry, os.X_OK))
        return subprocess.run([path], cwd=self.root, input=keys, env=self.env, check=True,
                              capture_output=True, text=True, timeout=5).stdout

    def test_install_run_and_update(self):
        result = self.install()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(str(self.dest), result.stdout)
        self.assertFalse(self.dest.is_symlink())
        self.assertTrue(self.entry.is_symlink())
        self.assertEqual(self.entry.resolve(), self.dest)
        self.assertEqual(self.dest.read_bytes(), SCRIPT.read_bytes())
        for args, expected in [([], '请选择'), (['--status'], 'IPv6'), (['--help'], 'jb --status')]:
            run = subprocess.run(['jb', *args], input='0\n', capture_output=True, text=True,
                                 cwd=self.root, env=self.env, check=True, timeout=5)
            self.assertIn(expected, run.stdout)
            if args:
                self.assertNotIn('请选择', run.stdout)
        self.download.write_text(SCRIPT.read_text() + '\n# new version\n')
        self.assertEqual(self.install().returncode, 0)
        self.assertEqual(self.dest.read_bytes(), self.download.read_bytes())

    def test_failed_update_and_name_conflict(self):
        self.assertEqual(self.install().returncode, 0)
        self.download.write_text('# wwpanni/jiaoben: jb\nif\n')
        self.assertNotEqual(self.install().returncode, 0)
        self.assertEqual(self.dest.read_bytes(), SCRIPT.read_bytes())
        self.assertFalse(list(self.work.glob('.jb.*')))
        self.assertEqual(self.entry.resolve(), self.dest)
        self.dest.write_text('other program\n')
        self.download.write_bytes(SCRIPT.read_bytes())
        self.assertNotEqual(self.install().returncode, 0)
        self.assertEqual(self.dest.read_text(), 'other program\n')

    def test_migrate_global_file_and_uninstall_from_another_directory(self):
        self.prepare_uninstall()
        self.bin_dir.mkdir()
        self.entry.write_text('# wwpanni/jiaoben: jb\n# old version\n')
        self.assertEqual(self.install().returncode, 0)
        self.assertTrue(self.entry.is_symlink())
        self.assertEqual(self.entry.resolve(), self.dest)
        unrelated = self.root / 'jb'
        unrelated.write_text('keep\n')
        output = self.menu('jb', '9\nn\n0\n')
        self.assertIn(str(self.dest), output)
        self.assertIn(str(self.entry), output)
        self.assertTrue(self.entry.is_file())
        self.assertIn('jb 已卸载', self.menu('jb'))
        self.assertFalse(self.dest.exists())
        self.assertFalse(self.entry.is_symlink())
        self.assertEqual(unrelated.read_text(), 'keep\n')

    def test_reinstall_elsewhere_and_uninstall_old_copy(self):
        self.prepare_uninstall()
        self.assertEqual(self.install().returncode, 0)
        other = self.root / 'new'
        other.mkdir()
        self.assertEqual(self.install(other).returncode, 0)
        self.assertEqual(self.entry.resolve(), other / 'jb')
        self.assertIn('jb 已卸载', self.menu(self.dest))
        self.assertFalse(self.dest.exists())
        self.assertTrue(self.entry.is_file())
        self.assertIn('jb 已卸载', self.menu(other / 'jb'))
        self.assertFalse(self.entry.is_symlink())

    def test_repair_missing_script_only_at_original_location(self):
        self.bin_dir.mkdir()
        self.entry.symlink_to(self.dest)
        self.assertNotEqual(self.install(self.root).returncode, 0)
        self.assertFalse((self.root / 'jb').exists())
        self.assertEqual(self.install().returncode, 0)
        self.assertEqual(self.entry.resolve(), self.dest)
        self.assertEqual(self.dest.read_bytes(), SCRIPT.read_bytes())

    def test_install_in_bin_does_not_link_to_itself(self):
        self.prepare_uninstall()
        self.bin_dir.mkdir()
        self.assertEqual(self.install(self.bin_dir).returncode, 0)
        self.assertFalse(self.entry.is_symlink())
        self.assertEqual(self.entry.read_bytes(), self.download.read_bytes())
        self.assertIn('jb 已卸载', self.menu(self.entry))
        self.assertFalse(self.entry.exists())

    def test_refuse_foreign_global_link_and_shared_directory(self):
        self.work.chmod(0o777)
        self.assertIn('目录不安全', self.install().stderr)
        self.work.chmod(0o700)
        self.bin_dir.mkdir()
        self.entry.symlink_to(self.download)
        self.assertNotEqual(self.install().returncode, 0)
        self.assertFalse(self.dest.exists())
        self.assertEqual(self.entry.resolve(), self.download)


class NetworkSwitchTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.config = self.root / 'sysctl.d'
        self.cc = self.root / 'ipv4/tcp_congestion_control'
        self.cc.parent.mkdir()
        self.cc.write_text('reno\n')
        self.available = self.cc.with_name('tcp_available_congestion_control')
        self.available.write_text('reno cubic bbr\n')
        self.switches = []
        for interface in ('all', 'default', 'lo', 'eth0.23'):
            switch = self.root / 'ipv6/conf' / interface / 'disable_ipv6'
            switch.parent.mkdir(parents=True)
            switch.write_text('0\n')
            self.switches.append(switch)

    def menu(self, keys, setup=''):
        harness = r'''
            source "$1" || exit 1
            net=$2; conf_dir=$net/sysctl.d; ipv6_disable=$net/disable
            jb_path=$net/jb; jb_entry=$net/bin/jb
            unset SSH_CLIENT SSH_CONNECTION
            is_root() { return 0; }
            modprobe() { return 1; }
        ''' + setup + '\nmain'
        result = subprocess.run(['bash', '-c', harness, 'test', SCRIPT, self.root],
                                input=keys, text=True, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, timeout=5, check=True)
        return result.stdout

    def test_uninstall_only_removes_jb_and_exits(self):
        installed = self.root / 'jb'
        installed.write_bytes(SCRIPT.read_bytes())
        self.menu('1\ny\n2\ny\n0\n')
        configs = {p: p.read_bytes() for p in self.config.iterdir()}
        output = self.menu('9\ny\n1\ny\n0\n')
        self.assertIn('9) 卸载 jb 脚本', output)
        self.assertIn('jb 已卸载', output)
        self.assertEqual(output.count('请选择'), 1)
        self.assertFalse(installed.exists())
        self.assertEqual(self.cc.read_text(), 'bbr\n')
        self.assertTrue(all(s.read_text() == '1\n' for s in self.switches))
        self.assertEqual({p: p.read_bytes() for p in self.config.iterdir()}, configs)

    def test_uninstall_cancel_no_permission_and_failure(self):
        installed = self.root / 'jb'
        installed.write_bytes(SCRIPT.read_bytes())
        for keys in ('9\n\n0\n', '9\nn\n0\n', '9\n'):
            self.assertIn('已取消', self.menu(keys))
        self.assertIn('没有修改权限', self.menu('9\ny\n0\n', 'is_root() { return 1; }'))
        self.assertIn('卸载失败', self.menu('9\ny\n0\n', 'rm() { return 1; }'))
        self.assertEqual(installed.read_bytes(), SCRIPT.read_bytes())

    def test_uninstall_refuses_missing_foreign_and_linked_files(self):
        self.assertIn('未安装 jb', self.menu('9\n0\n'))
        installed = self.root / 'jb'
        installed.write_text('other program\n')
        self.assertIn('拒绝删除', self.menu('9\ny\n0\n'))
        self.assertEqual(installed.read_text(), 'other program\n')
        linked = self.root / 'link'
        linked.symlink_to(SCRIPT)
        self.assertIn('拒绝删除', self.menu('9\ny\n0\n', 'jb_path=$net/link'))
        self.assertTrue(linked.is_symlink())

    def test_bbr_round_trip_and_independent_configs(self):
        output = self.menu('1\ny\n2\ny\n0\n')
        self.assertIn('1) 关闭 BBR', output)
        self.assertIn('2) 开启 IPv6', output)
        self.assertEqual(self.cc.read_text(), 'bbr\n')
        bbr = self.config / 'zz-net-bbr.conf'
        self.assertIn('tcp_congestion_control = bbr', bbr.read_text())
        self.assertEqual((self.config / 'zz-net-ipv6.conf').read_text().count('disable_ipv6 = 1'), 2)
        self.assertTrue(all(s.read_text() == '1\n' for s in self.switches))
        self.menu('1\ny\n2\ny\n0\n')
        self.assertEqual(self.cc.read_text(), 'reno\n')  # Prefer saved algorithm over cubic.
        self.assertIn('tcp_congestion_control = reno', bbr.read_text())
        self.assertTrue(all(s.read_text() == '0\n' for s in self.switches))

    def test_existing_bbr_prefers_cubic(self):
        self.cc.write_text('bbr\n')
        self.menu('1\ny\n0\n')
        self.assertEqual(self.cc.read_text(), 'cubic\n')

    def test_bbr_module_unavailable_then_loadable(self):
        self.available.write_text('reno cubic\n')
        self.assertIn('BBR 不可用', self.menu('1\ny\n0\n'))
        self.assertFalse(self.config.exists())
        self.menu('1\ny\n0\n', '''modprobe() {
            [[ $1 == tcp_bbr ]] && echo 'reno cubic bbr' > "$net/ipv4/tcp_available_congestion_control"
        }''')
        self.assertEqual(self.cc.read_text(), 'bbr\n')

    def test_partial_ipv6_and_ssh_guard(self):
        self.switches[-1].write_text('1\n')
        output = self.menu('3\n0\n', 'SSH_CONNECTION="2001:db8::1 1234 2001:db8::2 22"')
        self.assertIn('部分开启', output)
        self.assertIn('已阻止关闭', output)
        self.assertFalse(self.config.exists())
        self.menu('2\ny\n0\n')
        self.assertTrue(all(s.read_text() == '0\n' for s in self.switches))

    def test_read_only_cancel_and_kernel_disabled(self):
        (self.root / 'disable').write_text('1\n')
        output = self.menu('1\n\n0\n')
        self.assertIn('内核已禁用', output)
        self.assertNotIn('2) ', output)
        self.assertIn('已取消', output)
        self.assertIn('没有修改权限', self.menu('1\n0\n', 'is_root() { return 1; }'))
        self.assertEqual(self.cc.read_text(), 'reno\n')
        self.assertFalse(self.config.exists())

    def test_rollback_preserves_mixed_settings_and_previous_file(self):
        self.menu('2\ny\n0\n')
        self.switches[-1].write_text('0\n')
        config = self.config / 'zz-net-ipv6.conf'
        original = config.read_text()
        output = self.menu('2\ny\n0\n', 'mv() { return 1; }')
        self.assertIn('正在恢复原设置', output)
        self.assertEqual([s.read_text().strip() for s in self.switches], ['1', '1', '1', '0'])
        self.assertEqual(config.read_text(), original)
        self.assertEqual(list(self.config.iterdir()), [config])

    def test_foreign_config_untouched(self):
        self.config.mkdir()
        config = self.config / 'zz-net-bbr.conf'
        config.write_text('# custom config\n')
        self.assertIn('拒绝覆盖', self.menu('1\ny\n0\n'))
        self.assertEqual(config.read_text(), '# custom config\n')
        self.assertEqual(self.cc.read_text(), 'reno\n')
