/// Signing material for the update tests. Nothing here is a secret: the
/// private half of this key was thrown away once the signature below was
/// made.
library;

/// A throwaway key made for these tests with
/// `openssl dsaparam 2048 | openssl gendsa | openssl dsa -pubout`, the same
/// commands — and so the same 2048/224-bit shape — as the real one.
const testUpdateKey = '''
-----BEGIN PUBLIC KEY-----
MIIDQjCCAjUGByqGSM44BAEwggIoAoIBAQCUm7JgXZOLnRf0+OsjYvwHj5jc9V/6
seIvauz8B9AMBw0KlHph3Bc1gWu7RZxyQf0vxwqdGnJtB8qSBk70Z/o7mi4yVGJ9
AH0ZsfD+5f6xAzhqbH17RkpwiJGgFyx+5NVCjBhO4Gcw1oLhEZFsXN8bsL9Ibs7u
UOUH4tls+5IfT767ElzP0NGxcEDUNARNEfhzKZTkUYRVKMc93T1nVN5Gs9nNbvlE
FYSjzLT5yRIDxV/rOl7Y9uokbu5iEibuZj/qquAskfzsiyeX2efCLQVtChxd1xZD
AUfC9HvzD5Vb9NQ0o9wCo6dYv6yroo6p/ibxWMjyfY80Dyv8VbtAREfRAh0A5pbn
6kh9eO2DQgZj5sXzNE4CrYhJ8Wax7hXHQQKCAQBoIPxWauk0w5AzwKMmAI0lRB75
Qq36hG4Jn/VBnSG1WzgDGjw+Ssu9ltFEePyw9ID2O+9INOThCIVfgRJ5/DZimyZH
Kl/E/f+S+19u/OWlUMDVylp9goBjD6JqLixk6JwKYNKF13g6nc2FJ+OQOOdI7qxz
UHEYAaZgcZxhkuGg69zZvaytwd5ciiCxXoWbYSycIoerln3XAWxJdKczqhkmTv7I
MonAAdomCRjGuikM/t0K71NVcJ+PhmXthNu4SKYKuUYsNIOfr/I91OHrnASxLa25
CMDOJD9Wsu4oDudfvLI8dnI/UWS2mkdca1uv6a3xju+OSwc88kROK+S8dEksA4IB
BQACggEAP7vx0IHNo3U0w2AkOxQMy9o2PUV58sqvjmsU1udjcHZS46C7zNIpze8s
C681FGQqOxxVpgjE2fiNoOwu6CrZqn7ArZdsmgqH6DkxH+l+CUaQh4lgFMhE6Ody
+3oMR9FWd93Dh7Uwt41r/fHw37IC0j73PW5vbs1iaRJlSmgri7yVieNSr0G9y85Q
CWgay5qpY2/tj2ehjyC5Q9QEzDbi5LmwMNAG5yfMyMeQKZKZIkiTcWvUQQjXqPBS
y6DuULsTjUt+PGoq1+R/hps1Sjd3i0Lk7IWTiIi1tu2GfEX+cEFL5TrYTLPwEq3H
XSOV9AG0LVQS3VZ2iluO9mkvZKsVFA==
-----END PUBLIC KEY-----
''';

/// Signed with the private half of [testUpdateKey] by the same pipeline the
/// release job runs over the installer.
const testPayload = 'Kapy Notes update test payload\n';
const testPayloadSignature =
    'MD0CHC801NFC2Cq5BqSrRqLFKDMLPvJGAF2GHJP6RkICHQDLdVzyctiZWzAjFi4Y0lMbCn/Gfcqr3sYTwbQi';

/// A second throwaway key, made the same way for the AppImage tests, whose
/// private half was thrown away once the three signatures below were made.
const testAppImageKey = '''
-----BEGIN PUBLIC KEY-----
MIIDQjCCAjUGByqGSM44BAEwggIoAoIBAQD7wZzMK99a/r0w7aZCANmqLd0JU2v9
9ZCEovy5YUemVJTOKObAkaAuzmDDLuxLFzibI4T+Y5BgDfsxMdP9r+MKmHwS06pV
OSOVg2xEHRMuj7//gWT+lgAzB7UN8OFwUexmuUgDveRsl3cngymImJU2T4A6uv6e
ybrxldzJOcQEcPYPhw73Sp2FH6vyJLPrGxGfY7oLLsDnJS/DOvq/a1CPeS8B+dMr
pKJflf2GA9EcAyOXWV3CBWWppKIMI7r7YP14GqFplZb28e9vJBKbRn/qduFr4D8q
GGAGvR5KqJTlvGh6f2AtxA0qYMUhSlynEaXAvsxsTf4DOcI43hO6gGctAh0A5OLK
M6Kj+EffFJCnruqqr18TBxhsfECK4w6zYQKCAQBdzhwyj4/LYTtw37v11idejvOX
9QBIzDHqig2bLfZo3Y6BDZddDjGt5umXBArJzgF6F9pXcgmKfrlql5uNtGRmsU1/
n8TCH22LuoK3+2zTOLvLY7LfDCxgOiQpNNdnFNZ0ftMDbueSj0y2vgdQeGa0624f
fjI/0XIqb+Pmb1Guwzy+BvmHitPX8uVTKHn2QiNSndPamMKswyGcorZdFKmVq1F6
iSeJEiS3aBP+MYLJzaUgM40Ax9aVD5FIuRDutlQMfrz1E/sg1gRjXF4b3rTiDgfX
31PP9uvP5ljhuzMKDpGs548zzRzuMEUmWClxgcH+deaJHya/VJkzWkJsP8XaA4IB
BQACggEARtvJ/BSdLhkN2g7Ws0GY0cURhpVgaZVdgSZDNnUo6c4c1DLFuyU2xioQ
vzdPnRk9nVtPUUOmK9OovaHfdIFOY3zyvMpZn1IvtTC5pm3R6UE5GP/OL1djHAlz
ZCR9EE6r7JziKz0m+S56+rcXt4l2T6aHWfgfC9YSxLNTdsDk4omVumwaBBjyINQK
6A7I2stc2ruE2086yz/wyNRnI0wPrRwMDIMN9xo7p5l/ppmJildfl2dT9JW8RSBO
PyC4SBlHMUFUaJx+9WCic1UUe6Nm1r98jem+2JmEtoz5fhJBvPaxYDPJDIPtV/99
QkVx/ERYpD4YsonWXEhQiWEdHnYoUA==
-----END PUBLIC KEY-----
''';

/// ELF's e_machine for the two processors the AppImage is built for.
const testX64 = 0x3E;
const testArm64 = 0xB7;

/// The first twenty bytes of a type 2 AppImage for [machine] (a 64-bit
/// little-endian ELF with AppImage's magic in its padding), then a line of
/// text: enough for every check the updater makes.
List<int> testAppImage(int machine) => [
  0x7F, 0x45, 0x4C, 0x46, 2, 1, 1, 0, //
  0x41, 0x49, 2, 0, 0, 0, 0, 0, //
  2, 0, machine, 0, //
  ...'Kapy Notes AppImage test payload\n'.codeUnits,
];

/// [testAppImage] for each processor, and [testPayload] (no AppImage at
/// all), each signed with the private half of [testAppImageKey] by the
/// release job's pipeline.
const testAppImageX64Signature =
    'MD0CHQCyfZFpyPAck1L23yBBLpWS7pdf1TfvTIUltdg0AhwuuAyNjsOLmYB+Yszz+j/G+UBdUo9vyixgmQOf';
const testAppImageArm64Signature =
    'MDwCHHj1dPkRWG0PTmXUdYPdNJnagFgdwo20KzX/L2YCHB8bQovGF4GCNESJ5l93RPy4bOsoQsoOzoTITkY=';
const testPayloadAppImageKeySignature =
    'MDwCHBPgl94OH+NuxR+CA36hpU/BMLbXUAp/+XV9ljsCHFbmpIaAzZUZj5SqRkmDhC8c1JQrVnqP3uNnaFY=';
