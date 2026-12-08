# PR レビュー機能の計画と再開メモ

## 目指す操作

1. `:GitTraceReview [open|merged|all]` で、現在のリポジトリの GitHub PR を選ぶ。既定は `open` で、最大100件を表示する。
2. 専用タブの左に変更ファイル一覧、右に PR の Description を表示する。ファイル一覧で `p` を押すと unified diff、`d` を押すと Description が表示される。
3. ファイル一覧で `<CR>` を押すと、PR の実ファイルを別 worktree から開く。追加行と削除箇所が分かり、`<C-j>` / `]c` で次の変更、`<C-k>` / `[c` で前の変更に移動できる。その worktree で LSP が起動すれば、通常の定義ジャンプや参照検索を利用できる。
4. `v` で Viewed を切り替え、`q` でレビューを閉じる。Viewed は端末で保持し、同じ PR の同じ差分を開き直したときに復元する。PR コメント・承認・レビュー送信は対象外。

## 中断時点

- `plugin/git-trace.lua` にコマンドを追加済み。
- `lua/git-trace/provider/github.lua` に PR 一覧・詳細・ページネーション付き変更ファイルの取得と、取得中の head / base 更新チェックを追加済み。
- `lua/git-trace/review.lua` と `lua/git-trace/review/` に、レビュー画面、差分表示、別 worktree、Viewed 保存を実装済み。
- 実装は作業ツリーにあり、コミットしていない。中断前に `git diff --check` は通過した。動作テスト・回帰テスト・README 更新は未実施。

## 再開後の確認結果

- [x] 模擬 `gh` と一時 Git リポジトリで PR 選択、Description、差分プレビュー、実ファイル表示を確認した。追加・削除・リネーム、空白を含むパス、パッチが返らないファイルも検証した。
- [x] 元のブランチと未保存バッファを保ったまま fork PR の head を開けることを確認した。取得中の head 更新と、API・fetch の失敗も検証した。
- [x] `q`、直接のタブ閉鎖、Neovim 終了時に worktree が片付くことを確認した。元のタブを先に閉じた場合、worktree の作成中に終了した場合、未保存・保存済みの編集や未追跡ファイルがある場合も検証した。
- [x] Viewed の再起動後の復元、差分が変わったファイルだけの未読化、保存失敗時の表示をテストした。
- [x] テスト用 LSP と実際の `gopls` を使い、PR のファイルから同じ worktree 内の定義へジャンプできることを確認した。
- [x] `tests/review_spec.lua` に回帰テストを追加し、Neovim 0.10.0 と 0.12.6 で Plenary の全テストを実行した。
- [x] `<C-j>` と `<C-k>` での差分移動と、幅24列のファイル一覧で操作案内が折り返すことを検証した。
- [x] README にコマンド、キー操作、GitHub API の上限、Viewed の保存先、worktree と LSP の前提を記載し、lazy.nvim の遅延読み込み対象に `GitTraceReview` を追加した。
- [x] `.gitignore` でリポジトリ直下の `nvim.log` を除外した。

## 実環境での確認

- [x] 実際の GitHub リポジトリで一連の操作を通しで確認した。確認項目は PR の選択、Description、`p` での差分表示、`<CR>` での実ファイル表示、`q` での終了。fork PR がある場合は、その head を開く操作も確認項目に含む。
