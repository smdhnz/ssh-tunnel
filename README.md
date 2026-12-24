# ssh-tunnel

自宅サーバーのサービスを、クライアントイメージ不要で公開する最小構成。
既製品3つだけ：Caddy（VPS）＋ sshd（VPS）＋ ssh（自宅）。
管理画面・API・DB・自作CLI・自作Agentは無い。

実際に [fumiya.dev](https://fumiya.dev) の公開構成として使っている
（narou-proxy.fumiya.dev はこの仕組みで自宅サーバーから公開中）。

## 構成

```mermaid
flowchart LR
    visitor[訪問者] -->|HTTPS| caddy[Caddy<br/>VPS]
    caddy -->|127.0.0.1:18080| sshd[sshd<br/>VPS]
    sshd -->|SSH逆トンネル<br/>自宅から張る| tunnel[tunnelコンテナ<br/>自宅 docker compose]
    tunnel -->|app:3000| app[公開したいアプリ<br/>自宅 docker compose]
    player[マイクラ] -->|TCP 25565| sshd
    sshd --> tunnel2[tunnelコンテナ<br/>自宅 docker compose]
    tunnel2 -->|server:25565| mc[Minecraftサーバー]
```

- HTTP公開：訪問者 → Caddy（TLS自動取得） → VPSの 127.0.0.1:18080 → SSH逆トンネル → 自宅アプリ
- TCP公開：訪問者 → VPSの公開ポート（例 25565） → SSH逆トンネル → 自宅サービス。Caddyは通らない
- SSH接続は自宅からVPSへ張るので、自宅の内向きポート開放は不要
- UDPは不可（Minecraft Bedrock版など）

## なぜ専用ユーザーなのか

SSHは「誰としてログインするか」が必須。管理用ユーザーでやると、
鍵が漏れたときにシェルまで取られる。そこでシェルなし・鍵認証のみ・
ポート転送だけ許可した専用ユーザー `tunnel` をVPSに作り、
被害を「許可したポートの待ち受け」だけに閉じ込める。

接続先の `tunnel@tunnel.example.com` は
前半がVPS側のユーザー名、後半がVPSを指すDNS名。別物。

## 前提

- VPS 1台（Ubuntu想定、SSHでログインできること。月500円程度の最小構成で足りる）
- 自宅サーバー（Docker / docker compose が動くこと）
- 独自ドメインと、そのDNSを編集できる権限
- 自宅の内向きポート開放は不要。固定IPも不要

## セットアップ

### 1. VPS側

```bash
# トンネル専用ユーザー（シェルなし）
sudo useradd -m -s /usr/sbin/nologin tunnel
sudo install -d -m 700 -o tunnel -g tunnel /home/tunnel/.ssh

# sshd設定（vps/sshd/tunnel.conf を配置して再起動）
sudo cp vps/sshd/tunnel.conf /etc/ssh/sshd_config.d/tunnel.conf
sudo systemctl restart ssh

# Caddy（vps/caddy/ を ~/servers/caddy/ に置いて起動）
cd ~/servers/caddy && docker compose up -d
```

自宅の公開鍵を `/home/tunnel/.ssh/authorized_keys` に、
待ち受けポートを固定して登録する（`vps/sshd/authorized_keys.example` 参照）。
`restrict` だけでは port-forwarding も無効になるため、明示が必要。

### 2. 自宅側

```bash
ssh-keygen -t ed25519 -f ~/.ssh/tunnel_ed25519 -N ""
```

公開鍵（`~/.ssh/tunnel_ed25519.pub`）をVPSの authorized_keys へ。
あとは公開したいサービスの docker compose に `home/tunnel-service.yml` の
tunnelサービスを足すだけ。アプリのホストポート公開は不要
（composeネットワーク内で `app:3000` のように直接届く）。

### 3. DNS

ドメインのDNS管理画面（レジストラやCloudflare、Vercelなど）で、
次のAレコードを作る。値はどちらもVPSのIPv4アドレス。

| 名前 | 種別 | 値 | 用途 |
|---|---|---|---|
| `app` | A | VPSのIP | 公開したいサービス（`app.example.com`） |
| `tunnel` | A | VPSのIP | SSH接続先の名前（`tunnel.example.com`） |

- 公開サービスを増やすときは、そのサブドメインのAレコードを同じVPSへ向けるだけ。
  ワイルドカード（`*` → VPS）にしておくと、サブドメイン追加時のDNS作業が無くなる
- TLS証明書はCaddyがLet's Encryptから自動取得する。事前準備は不要だが、
  取得には「そのドメインがVPSを指している」ことが必要なので、DNSを先に済ませる
- VPSのファイアウォールで 80 / 443（HTTP公開）と 22（SSH）、
  TCP公開するポート（例 25565）が開いていることを確認する。
  クラウド側のセキュリティグループがある場合はそちらも
- 反映確認：`dig +short app.example.com A` がVPSのIPを返せばOK

### 4. 動作確認

```bash
# 自宅側：tunnelコンテナが落ちずに常駐しているか
docker compose ps
docker compose logs tunnel

# 外部から：公開URLが応答するか
curl -I https://app.example.com/

# TCP公開（Minecraft等）：ポートが開いているか
nc -vz tunnel.example.com 25565
```

つながらないときは、順に切り分ける。

1. DNSがVPSを指しているか（上のdig）
2. VPSで待ち受けているか：`ss -tln | grep 18080`（VPS上）
3. tunnelコンテナのログに認証エラーが出ていないか
   （authorized_keysの `permitlisten` と `-R` のポートが揃っているか）
4. Caddyのログ：`docker compose logs caddy`（VPS上、証明書取得の失敗など）

## 運用

- HTTP公開を足す：Caddyfileに3行、authorized_keysに permitlisten を1つ、
  自宅composeのtunnelに `-R` を1つ。Caddyは validate → reload
- TCP公開を足す：authorized_keysに `permitlisten="*:25565"`、
  自宅composeのtunnelに `-R 0.0.0.0:25565:server:25565`
- 削除はその逆。対応表は Caddyfile / authorized_keys / compose の3か所だけ
- TCP公開にはTLSもIP制限も付かない。認証のあるサービスだけにすること。
  接続元IPは 127.0.0.1 に見える（IP BANは効かない）

## セキュリティ

- 鍵が漏れても被害は許可ポートの待ち受けだけ。シェル・PTY・転送・agent・X11は全部不可
- VPSの新規ポートは開けていない。既存sshdに相乗り
- 自宅の内向きポート開放なし。公開サービスはホストポート公開なし

## ライセンス

MIT
