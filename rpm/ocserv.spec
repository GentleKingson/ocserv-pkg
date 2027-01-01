Name:           ocserv
Version:        %{ocserv_version}
Release:        %{pkg_revision}.el%{rhel}
Summary:        OpenConnect VPN server
License:        GPL-2.0-or-later AND LGPL-2.1-only AND BSD-3-Clause AND MIT
URL:            https://www.infradead.org/ocserv/
Source0:        %{url}download/ocserv-%{version}.tar.xz
Source1:        ocserv.conf
Source2:        ocserv.pam
Vendor:         GentleKingson/ocserv-pkg

BuildRequires:  gcc meson ninja-build pkgconf-pkg-config gperf tar xz findutils diffutils
BuildRequires:  protobuf-c-compiler protobuf-c-devel libtalloc-devel libxcrypt-devel libev-devel
BuildRequires:  gnutls-devel >= 3.8.2
BuildRequires:  nettle-devel krb5-devel libtasn1-devel lz4-devel libmaxminddb-devel libnl3-devel
BuildRequires:  liboath-devel pam-devel readline-devel libseccomp-devel systemd-devel systemd-rpm-macros
BuildRequires:  radcli-devel >= 1.2.5
BuildRequires:  cjose-devel libcurl-devel jansson-devel openssl-devel ipcalc iproute
%if 0%{?rhel} >= 10
BuildRequires:  /usr/share/licenses/epel-release/GPL-2.0-only.txt
%else
# EL9 added the size_t array functions without bumping the TALLOC_2.4.4 symbol version.
Requires:       libtalloc%{?_isa} >= 2.4.4-2
%endif
Requires:       gnutls >= 3.8.2
Requires:       systemd iproute pam nftables
Requires(pre):  shadow-utils openssl coreutils glibc-common systemd
Recommends:     iputils

%description
OpenConnect server implements the OpenConnect SSL VPN protocol using
TLS and DTLS, with password, PAM, certificate and OpenID Connect authentication.

%prep
%autosetup

%build
%meson -Dc_std=gnu99 -Dtests=false -Dpam=enabled -Dradius=enabled \
    -Dgssapi=enabled -Dliboath=enabled -Dlibnl=enabled -Dmaxmind=enabled \
    -Dlz4=enabled -Dseccomp=enabled -Dsystemd=enabled -Dlatency-stats=enabled \
    -Doidc-auth=enabled -Dlocal-llhttp=true
%meson_build

%install
%meson_install
# EL10 ships the current verbatim GPLv2 text with the FSF URL instead of the retired postal address.
%if 0%{?rhel} >= 10
cp /usr/share/licenses/epel-release/GPL-2.0-only.txt COPYING
%endif
sed -i '/^# along with this file; if not, write to the Free Software Foundation,$/,+1c# along with this file; if not, see <https://www.gnu.org/licenses/>.' %{buildroot}%{_libexecdir}/ocserv-fw
install -Dm644 doc/systemd/standalone/ocserv.service %{buildroot}%{_unitdir}/ocserv.service
install -Dm644 %{SOURCE2} %{buildroot}%{_sysconfdir}/pam.d/ocserv
install -Dm644 %{SOURCE1} %{buildroot}%{_sysconfdir}/ocserv/ocserv.conf
sed -i -e 's|/etc/ssl/certs/ssl-cert-snakeoil.pem|/etc/pki/ocserv/public/server.crt|g' \
       -e 's|/etc/ssl/private/ssl-cert-snakeoil.key|/etc/pki/ocserv/private/server.key|g' \
       %{buildroot}%{_sysconfdir}/ocserv/ocserv.conf
install -Dm755 doc/scripts/ocserv-script %{buildroot}%{_bindir}/ocserv-script
install -Dm644 doc/profile.xml %{buildroot}%{_sharedstatedir}/ocserv/profile.xml
mkdir -p %{buildroot}%{_sharedstatedir}/ocserv/run

%check
for flag in HAVE_PAM HAVE_RADIUS HAVE_GSSAPI HAVE_LIBOATH HAVE_LIBNL HAVE_MAXMIND \
    HAVE_LZ4 HAVE_LIBSECCOMP HAVE_LIBSYSTEMD CAPTURE_LATENCY_SUPPORT ENABLE_COMPRESSION \
    LINUX_NAMESPACES SUPPORT_OIDC_AUTH; do
    grep -w "^#define $flag" %{_vpath_builddir}/config.h || exit 1
done

%pre
set -e
# EPEL's outgoing postun marks the service for restart, even during upgrades.
if [ "$1" -gt 1 ] && [ -x /usr/sbin/ocserv-genkey ] && [ -d /run/systemd/system ] && systemctl is-active --quiet ocserv.service; then
    echo 'Stop the EPEL ocserv service in a maintenance window before migrating.' >&2
    exit 1
fi
getent group ocserv >/dev/null || groupadd -r ocserv
getent passwd ocserv >/dev/null || useradd -r -g ocserv -s /sbin/nologin -d /var/lib/ocserv -M ocserv

cd /etc/pki
key=ocserv/private/server.key
cert=ocserv/public/server.crt
if [ ! -e "$key" ] && [ ! -L "$key" ] && [ ! -e "$cert" ] && [ ! -L "$cert" ]; then
    umask 077
    mkdir -p -m 755 ocserv ocserv/public
    mkdir -p ocserv/private
    tmp=$(mktemp -d ocserv/private/.cert.XXXXXX)
    trap 'rm -rf "$tmp"' EXIT
    openssl req -x509 -newkey rsa:3072 -nodes -days 365 -subj /CN=localhost \
        -keyout "$tmp/key" -out "$tmp/cert"
    chmod 644 "$tmp/cert"
    ln "$tmp/key" "$key"
    ln "$tmp/cert" "$cert" || { rm -f "$key"; exit 1; }
fi

%preun
%systemd_preun ocserv.service
# The chroot persists across boots and can contain sockets from earlier instances.
if [ "$1" -eq 0 ]; then
    for socket in %{_sharedstatedir}/ocserv/run/ocserv-socket.*; do
        if [ -S "$socket" ]; then rm -f "$socket" || exit 1; fi
    done
fi

%postun
if [ "$1" -eq 0 ] && [ -d /run/systemd/system ]; then
    systemctl daemon-reload
fi

%files
%license COPYING src/llhttp/LICENSE src/inih/LICENSE.txt
%doc README.md AUTHORS doc/README-oidc.md doc/README-radius.md
%dir %{_sysconfdir}/ocserv
%config(noreplace) %{_sysconfdir}/ocserv/ocserv.conf
%config(noreplace) %{_sysconfdir}/pam.d/ocserv
%dir %{_sharedstatedir}/ocserv
%dir %{_sharedstatedir}/ocserv/run
%config(noreplace) %{_sharedstatedir}/ocserv/profile.xml
%{_unitdir}/ocserv.service
%{_sbindir}/ocserv
%{_sbindir}/ocserv-worker
%{_bindir}/occtl
%{_bindir}/ocpasswd
%{_bindir}/ocserv-script
%{_libexecdir}/ocserv-fw
%{_mandir}/man8/oc*.8*
