# Certyfikat do podpisu builda dla TestFlight

Tę gałąź zapisuje workflow „TestFlight” (ci/asc.py). Nie edytuj jej ręcznie.

- `dist.cer` — certyfikat „Apple Distribution” (część publiczna),
- `dist.key.pem` — jego klucz prywatny, zaszyfrowany (PKCS#8, AES-256). Hasło jest wyprowadzane z sekretu
  `ASC_KEY_P8` w trakcie przebiegu i nigdzie nie jest zapisane,
- `meta.json` — identyfikator certyfikatu w App Store Connect i data ważności.

Dzięki temu CI nie tworzy i nie unieważnia certyfikatu przy każdej wysyłce (Apple wysyła maila przy każdym
unieważnieniu). Żeby zacząć od zera: usuń tę gałąź i certyfikat w developer.apple.com → Certificates.
