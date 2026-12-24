# ssh-tunnel

自宅サーバーのサービスを、**docker composeファイルの設定だけ**で公開する最小構成。
管理画面・API・DB・自作CLI・自作Agent・クライアントイメージは無い。
設定ファイルは compose.yml の中（`configs:` のインライン）に全部入っている。

実際に [fumiya.dev](https://fumiya.dev) の公開構成として使っている。

## 構成

```mermaid
flowchart LR
    visitor[訪問者] -->|HTTPS| caddy[Caddy<br/>VPS compose]
    caddy -->|127.0.0.1:18081| sshd[sshdコンテナ<br/>VPS compose :22222]
    sshd -->|SSH逆トンネル<br/>自宅から張る| tunnel[tunnelコンテナ<br/>自宅 gateway compose]
    tunnel --> gateway[振り分けCaddy<br/>自宅 gateway compose]
    gateway -->|ラベルで自動振り分け| app[公開アプリ<br/>自宅 compose]
    player[マイクラ] -->|TCP 25565| sshd
    sshd --> tunnel2[tunnelコンテナ<br/>mc-server compose]
    tunnel2 -->|server:25565| mc[Minecraftサーバー]
```

- VPS側は compose.yml 1枚（Caddy＋sshdコンテナ）。ホストへのユーザー作成もsshd設定変更も不要
- 自宅側は gateway の compose.yml 1枚（振り分けCaddy＋tunnel＋証明書許可のask）
- アプリ公開は、そのアプリの compose にラベル2行とネットワーク1行を足すだけ。
  VPSにもDNSにも触らない
- SSH接続は自宅からVPSへ張るので、自宅の内向きポート開放は不要。固定IPも不要
- UDPは不可（Minecraft Bedrock版など）

## なぜ専用ユーザーなのか

SSHは「誰としてログインするか」が必須。管理用ユーザーでやると、
鍵が漏れたときにシェルまで取られる。そこでシェルなし・鍵認証のみ・
ポート転送だけ許可した専用ユーザー `tunnel` をsshdコンテナ内に作り、
被害を「許可したポートの待ち受け」だけに閉じ込める。

接続先の `tunnel@tunnel.example.com` は
前半がsshdコンテナ内のユーザー名、後半がVPSを指すDNS名。別物。

## 前提

- VPS 1台（Docker / docker compose が動くこと。月500円程度の最小構成で足りる）
- 自宅サーバー（Docker / docker compose が動くこと）
- 独自ドメインと、そのDNSを編集できる権限

## セットアップ

### 1. DNS

ドメインのDNS管理画面で、次のAレコードを作る。値はどちらもVPSのIPv4アドレス。

| 名前 | 種別 | 値 | 用途 |
|---|---|---|---|
| `*.home` | A | VPSのIP | 公開サービス全部（`app.home.example.com` 等） |
| `tunnel` | A | VPSのIP | SSH接続先の名前（`tunnel.example.com`） |

- VPSのファイアウォールで 80 / 443（HTTP公開）、22222（SSHトンネル）、
  TCP公開するポート（例 25565）が開いていることを確認する
- 反映確認：`dig +short tunnel.example.com A` がVPSのIPを返せばOK

### 2. 自宅側（gateway）

```bash
git clone https://github.com/smdhnz/ssh-tunnel.git
ssh-keygen -t ed25519 -f ~/.ssh/tunnel_ed25519 -N ""
mkdir -p ~/servers/gateway
cp ssh-tunnel/home/gateway-compose.yml ~/servers/gateway/compose.yml
sed -i 's/example\.com/your-domain.example/g' ~/servers/gateway/compose.yml
cd ~/servers/gateway && docker compose up -d
```

`*.home` 配下以外の名前（例 `app.example.com`）も公開したい場合は、
gateway compose の ask サービスの `EXTRA_DOMAINS` にカンマ区切りで足す。

### 3. VPS側

```bash
git clone https://github.com/smdhnz/ssh-tunnel.git
mkdir -p ~/servers
cp ssh-tunnel/vps/compose.yml ~/servers/compose.yml
sed -i 's/example\.com/your-domain.example/g' ~/servers/compose.yml
# authorized-keys の公開鍵を、自宅の ~/.ssh/tunnel_ed25519.pub の内容に置き換える
cd ~/servers && docker compose up -d --build
```

sshdのホスト鍵は初回起動時にボリュームへ自動生成される。

### 4. アプリを公開する

アプリの compose にラベルとネットワークを足して `docker compose up -d` するだけ。
`home/app-compose.example.yml` 参照。証明書は最初のアクセス時に自動取得される
（許可判定は自宅gatewayのaskが、自分のドメイン配下だけを通す）。

TCP公開（Minecraft等）は、対象の compose に tunnel サービスを足す
（`-R 0.0.0.0:25565:server:25565 -p 22222 tunnel@tunnel.example.com`）。
VPS側の authorized-keys に `permitlisten="*:25565"` が要る（同梱済み）。

## 動作確認

```bash
curl -I https://app.home.example.com/     # 外部から応答するか
docker compose logs tunnel                # 自宅側：認証エラーが出ていないか
nc -vz tunnel.example.com 25565           # TCP公開の確認
```

つながらないときは、DNS → VPSの待ち受け（`ss -tln | grep 18081`）→
tunnelのログ → Caddyのログ、の順に切り分ける。

## セキュリティ

- 鍵が漏れても被害は許可ポートの待ち受けだけ。シェル・PTY・転送・agent・X11は全部不可
- VPSホストには何も入れない。全部コンテナの中
- 自宅の内向きポート開放なし。アプリのホストポート公開もなし
- TCP公開にはTLSもIP制限も付かない。認証のあるサービスだけにすること。
  接続元IPは 127.0.0.1 に見える（IP BANは効かない）

## ライセンス

MIT
