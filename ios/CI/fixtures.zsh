#!/bin/zsh
set -eu
umask 077
d=$(cat build/checks/qrdevice)
docs=$(xcrun simctl get_app_container "$d" nz.kapo.sendmyhealth data)/Documents
cp "$PACKAGES"/checkouts/fit-swift-sdk/Tests/FITSwiftSDKTests/TestData/HrMesgTestActivity.fit "$docs/activity.fit"
mkdir -p build/checks/tls
cd build/checks/tls
export PATH="$(brew --prefix openssl@3)/bin:$PATH"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -keyout ca.key -out ca.pem -subj "/CN=Disposable Health Simulator CA" -addext basicConstraints=critical,CA:true -addext keyUsage=critical,keyCertSign
for name in localhost client; do
  openssl req -newkey rsa:2048 -nodes -keyout "$name.key" -out "$name.csr" -subj "/CN=$name"
  printf 'basicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth,clientAuth\nsubjectAltName=DNS:%s\n' "$name" > ext
  openssl x509 -req -in "$name.csr" -CA ca.pem -CAkey ca.key -CAcreateserial -out "$name.crt" -days 1 -extfile ext
done
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -keyout bad.key -out bad.crt -subj "/CN=localhost" -addext subjectAltName=DNS:localhost
openssl pkcs12 -export -inkey client.key -in client.crt -out "$docs/client.p12" -passout stdin -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 <<< "fixture"
openssl x509 -in ca.pem -outform der -out ca.der
xcrun simctl keychain "$d" add-root-cert ca.der
cp "$docs/client.p12" .
cp "$SOURCE/CI/pair.png" "$docs/setup.png"
