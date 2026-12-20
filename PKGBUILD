# Maintainer: JappeOS

pkgname=jappeos_themes
pkgver=1.0.1
_tag=main-v1.0.1-1
pkgrel=1
pkgdesc="Default themes for JappeOS"
arch=('any')
url="https://github.com/JappeOS/$pkgname"
license=('CC-BY-SA-3.0')
source=("$pkgname-$pkgver.tar.gz::$url/archive/refs/tags/$_tag.tar.gz")
sha256sums=('SKIP')

package() {
  local _bundle="$srcdir/$pkgname-$_tag"
  cd "$_bundle"

  local themes_dir="$pkgdir/usr/share/jappeos/themes"

  install -dm755 "$themes_dir"
  find "$_bundle" -maxdepth 1 -type f -iname '*.json' \
    -exec install -m644 -t "$themes_dir" '{}' +

  ln -s jappeos-blackwhite.json "$themes_dir/default.json"
}
