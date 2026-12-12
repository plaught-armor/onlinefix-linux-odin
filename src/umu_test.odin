package ofl

import "core:testing"

@(test)
umu_way_by_system :: proc(t: ^testing.T) {
	Case :: struct {
		release:        string,
		pkexec, ostree: bool,
		way:            Umu_Way,
		tag:            string,
	}
	cases := [?]Case {
		{"NAME=\"Arch Linux\"\nID=arch\n", true, false, .Pacman, ""},
		{"NAME=\"CachyOS Linux\"\nID=\"cachyos\"\nID_LIKE=\"arch\"\n", true, false, .Pacman, ""},
		{"NAME=\"SteamOS\"\nID=steamos\nID_LIKE=arch\n", true, false, .Own, ""},
		{"NAME=\"Fedora Linux\"\nID=fedora\nVERSION_ID=43\n", true, false, .Dnf, "fc43"},
		{"NAME=\"Bazzite\"\nID=bazzite\nID_LIKE=\"rhel centos fedora\"\nVERSION_ID=43\n", true, true, .Own, ""},
		{"NAME=\"Nobara Linux\"\nID=nobara\nID_LIKE=\"rhel centos fedora\"\nVERSION_ID=42\n", true, false, .Own, ""},
		{"NAME=\"Ubuntu\"\nID=ubuntu\nID_LIKE=debian\nVERSION_CODENAME=noble\nUBUNTU_CODENAME=noble\n", true, false, .Apt, "ubuntu-noble"},
		{"NAME=\"Linux Mint\"\nID=linuxmint\nID_LIKE=\"ubuntu debian\"\nVERSION_CODENAME=xia\nUBUNTU_CODENAME=noble\n", true, false, .Apt, "ubuntu-noble"},
		{"NAME=\"Debian GNU/Linux\"\nID=debian\nVERSION_ID=\"13\"\nVERSION_CODENAME=trixie\n", true, false, .Apt, "debian-13"},
		{"NAME=NixOS\nID=nixos\n", true, false, .Own, ""},
		{"NAME=\"Arch Linux\"\nID=arch\n", false, false, .Own, ""},
		{"", true, false, .Own, ""},
	}
	for c in cases {
		way, tag := umu_way(c.release, c.pkexec, c.ostree)
		testing.expectf(t, way == c.way && tag == c.tag, "%q: got %v %q, want %v %q", c.release, way, tag, c.way, c.tag)
	}
}

@(test)
os_release_values :: proc(t: ^testing.T) {
	release := "ID_LIKE=arch\nID=\"cachyos\"\n  PRETTY_NAME='CachyOS'\n"
	testing.expect_value(t, os_release_value(release, "ID"), "cachyos")
	testing.expect_value(t, os_release_value(release, "ID_LIKE"), "arch")
	testing.expect_value(t, os_release_value(release, "PRETTY_NAME"), "CachyOS")
	testing.expect_value(t, os_release_value(release, "VERSION_ID"), "")
}
