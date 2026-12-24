# frp-tunnel

自宅サーバーのサービスを、**docker composeファイルの設定だけ**で公開する最小構成。
管理画面・API・DB・自作CLI・自作Agent・クライアントイメージは無い。
設定ファイルは compose.yml の中（`configs:` のインライン）に全部入っている。

実際に [fumiya.dev](https://fumiya.dev) の公開構成として使っている。

## 構成

```mermaid
flowchart LR
    visitor[訪問者] -->|HTTPS| caddy[Caddy<br/>VPS compose]
    caddy -->|127.0.0.1:18082| frps[frps<br/>VPS compose :27000]
    frps -->|frpトンネル<br/>自宅から張る| frpc[frpcサイドカー<br/>アプリcompose]
    frpc --> app[公開アプリ]
    player[マイクラ] -->|TCP 25565| frps
    frps --> frpc2[frpcサイドカー<br/>mc-server compose]
    frpc2 --> mc[Minecraftサーバー]
```

- VPS側は compose.yml 1枚（Caddy＋frps＋証明書許可のask）
- 自宅側にgatewayは無い。公開したいアプリの compose に frpc サイドカーを追記するだけ
- アプリ追加時にVPSもDNSも触らない。名前は `customDomains` で任意（`app.example.com` 等）、
  `subdomain` 指定なら `photos.home.example.com` 形式
- basic認証・IP制限は、VPS側Caddyfileに名前ごとに明示的に書いたときだけ効く。既定は素通し
- 接続は自宅からVPSへ張るので、自宅の内向きポート開放は不要。固定IPも不要
- UDPは不可（Minecraft Bedrock版など）

## 前提

- VPS 1台（Docker / docker compose が動くこと。月500円程度の最小構成で足りる）
- 自宅サーバー（Docker / docker compose が動くこと）
- 独自ドメインと、そのDNSを編集できる権限

## セットアップ

### 1. DNS

ドメインのDNS管理画面で、次のAレコードを作る。値はどちらもVPSのIPv4アドレス。

| 名前 | 種別 | 値 | 用途 |
|---|---|---|---|
| `*.home` | A | VPSのIP | サブドメイン公開（`photos.home.example.com` 等） |
| `tunnel` | A | VPSのIP | frp接続先の名前（`tunnel.example.com`） |
| 公開名（例 `app`） | A | VPSのIP | `customDomains` で任意の名前を使う場合 |

- VPSのファイアウォールで 80 / 443（HTTP公開）、27000（frp）、
  TCP公開するポート（例 25565）が開いていることを確認する
- 反映確認：`dig +short tunnel.example.com A` がVPSのIPを返せばOK

### 2. トークンを決める

```bash
openssl rand -hex 24
```

この値をVPS側 `auth.token` と自宅側 `FRP_TOKEN` の両方に使う。
漏れると第三者がサービスを登録できてしまうので、鍵と同じ扱いにする。

### 3. VPS側

```bash
git clone https://github.com/smdhnz/ssh-tunnel.git
mkdir -p ~/servers
cp ssh-tunnel/vps/compose.yml ~/servers/compose.yml
sed -i 's/example\.com/your-domain.example/g' ~/servers/compose.yml
# auth.token の CHANGE_ME を手順2のトークンに置き換える
cd ~/servers && docker compose up -d
```

### 4. 自宅側（アプリ公開）

公開したいアプリの compose に、`home/app-compose.example.yml` の
`tunnel` サービスと `configs:` を追記する。`FRP_TOKEN` と名前・ポートを
自分のものに置き換えて `docker compose up -d` すれば公開される。

## セキュリティ

- frpc↔frps間はTLS＋トークン認証。トークンが無いクライアントは登録できない
- TCPで公開できるポートは frps の `allowPorts` で制限する
- 証明書のon-demand取得は ask が `*.home.example.com` と
  `EXTRA_DOMAINS` の名前だけに許可する（第三者のドメインで発行させない）
- イメージは公式（fatedier/frps・frpc）のバージョン固定を使う

## ライセンス

MIT
