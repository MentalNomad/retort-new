# Retort for Discourse

[English](#english) · [简体中文](#简体中文)

## English

**This fork starts in read-only mode.** Members can see historical emoji counts on posts they can read. Retort adds its own post menu controls and keeps Discourse Likes and the official Discourse Reactions plugin independent. If both plugins are enabled, you may see two sets of controls.

This MIT-licensed fork builds on [xmmdzr/retort-new](https://github.com/xmmdzr/retort-new/tree/99f81f8dcbdd03d654b30338b20503c71b6440d8) and [gdpelican/retort](https://github.com/gdpelican/retort/tree/edba09ca765abe1f5a8c72266d67d34108285f7d). It keeps the plugin name `retort`, existing site settings, the [Glimmer post menu](https://meta.discourse.org/t/341014) and the built-in emoji picker. See [GitHub Actions](https://github.com/MentalNomad/retort-new/actions/workflows/discourse-plugin.yml) for test results on stable and latest.

### How history and ownership work

- **History** is a count of entries from the original `post_details` records with `extra = 'retort'`. Retort reads both `emoji|retort` username arrays and early `retort_ID` records containing `username|emoji`. Exact duplicate names within one array count once. Known emoji aliases are grouped for display without changing the original keys. Invalid rows are skipped individually. Missing emoji artwork falls back to text.
- **Current reactions** use a new `retort_memberships` table. The installation migration creates the table and leaves historical records untouched. A new choice belongs to the signed-in account ID. Renaming an account or reusing a name cannot transfer ownership. A merge combines choices and collapses duplicates for the same post and emoji. Anonymization keeps the account ID. Hard deletion clears the account link and retains an anonymous count. Permanently deleting a post removes its current reactions.
- **Before import** the two counts stay separate. Retort shows no names and historical entries stay read-only. The original names remain in the database and backups. Consider your retention policy before deploying.
- **Who can see counts** — Signed-in readers with access to the post can see counts even when replies are closed or the topic is archived. Guests, hidden or deleted posts and excluded categories are omitted. Writing also requires reply permission, an open and unarchived topic, and an account that is not silenced.

### Install or upgrade on a self-hosted site

First back up the database, uploads and `containers/app.yml`. Restore the backup on a private staging site. **Replace any previous Retort installation command** so there is only one plugin directory named `retort`. For a [standard single-container installation](https://meta.discourse.org/t/19157), find the `cmd` list under `cd: $home/plugins` in `hooks.after_code` of `/var/discourse/containers/app.yml`. Keep the other plugins. Choose one method.

#### Clone from GitHub

Add this line to the command list. For repeatable builds, pin the checkout to the commit you tested. Keep tokens out of the URL and configuration.

```yaml
- git clone https://github.com/MentalNomad/retort-new.git retort
```

#### Use an offline package

From the repository root, create an archive with a top-level `retort/` directory. Include `db` for the migration.

```sh
git archive --format=tar.gz --prefix=retort/ -o retort.tar.gz HEAD plugin.rb app assets config db lib LICENSE.md README.md
```

Copy `retort.tar.gz` to `/var/discourse/shared/standalone/` on the host. The standard single-container setup mounts that directory at `/shared`. Check the mount on custom installations. Add the following line to the command list, retain the archive for rebuilds and replace it before each upgrade.

```yaml
- tar -xzf /shared/retort.tar.gz
```

#### Rebuild and verify

A rebuild briefly interrupts service. Run on the staging host.

```sh
cd /var/discourse
./launcher rebuild app
./launcher enter app
```

Inside the container, run `bin/rake retort:audit` from the Discourse root. The read-only audit lists skipped detail IDs and reasons and reports the displayed entry count. Investigate unexpected totals or missing history. It cannot establish identity or recover missing data.

1. Confirm `retort_enabled`, `enable_emoji` and `retort_read_only` are on. Check old topics, private posts, mobile layouts, custom emoji and normal Likes. Compare original row IDs, post IDs, keys and values to your backup. A matching visible count alone cannot prove preservation.
2. Leave writes off until you have reconciled the data. On staging, test additions, repeated requests, simultaneous users, undo and account changes before enabling writes on a live site. When writes are on, click the smile icon under an eligible post. Choose an emoji, reload and click the highlighted choice to undo. A second browser can check real-time updates.
3. To pause edits, turn on `retort_read_only`. To hide Retort entirely, turn off `retort_enabled`. Both settings retain stored data. Account merges and deletions still apply. Older versions cannot display the new table and may edit original rows. Back up both stores before a rollback.

### Optional one-time import

Use this on a private restore first. Keep `retort_read_only` on, pause account changes and remove any older Retort writer. Installing this fork does not start the import. Run these commands in the Discourse root inside the container.

1. Preview with `bin/rake retort:import`. Check the reported row and entry totals, duplicate choices, existing memberships and proposed insertions. For valid rows, `entries = duplicates + existing + to_insert + unresolved`. The preview leaves both stores untouched.
2. Review the reported detail IDs and reasons privately. The importer matches current usernames using Discourse normalization. Verify that names have not been reassigned on your site. An early numeric ID must also agree. Malformed rows, missing posts, unmatched names, conflicting IDs, accounts created after the source record’s last update or an empty source block the entire import. Leave the original data available for review.
3. After verifying a backup and the preview, run `bin/rake 'retort:import[apply]'`. Only this command writes. It commits the new memberships and a completion flag together. It preserves multiple emoji per member and post, groups aliases and keeps existing memberships unchanged. There are no Like events or notifications.
4. **Imported times are estimates.** Both `created_at` and `updated_at` are the original post’s creation time plus exactly **10 minutes**. Each reply uses its own time. Existing and future reactions retain their real timestamps.
5. Reload and verify the inserted count and a sample of topics. Retort now reads only `retort_memberships`. Each emoji has a single count, the viewer’s choice is highlighted and hovering shows up to two current usernames. Members can undo imported choices once writes are allowed. Repeating the import is a no-op, even if someone has withdrawn a choice.

Original `post_details` remain untouched. Keep the completion flag in `plugin_store_rows` with the membership data. Restore a consistent pre-import backup on staging to undo the switch. Clearing just the flag can double count entries.

### Settings

| Setting | Effect |
| --- | --- |
| `retort_read_only` | On by default. Blocks additions and removals on the server and hides the picker. The original records always stay read-only. |
| `retort_limited_emoji_set` | Off by default. Use the full picker or restrict choices to the list below. |
| `retort_allowed_emojis` | Choices in limited mode, such as `heart` and `+1`. |
| `retort_allow_multiple_reactions` | On by default. When off, adding a new choice replaces only that member’s current choices on the post. |
| `retort_disabled_categories` | Category names separated by `\|`, case insensitive. |
| `retort_max_per_day` | Defaults to 50 additions per day. Undo is free. Trust levels 2–4 have separate multipliers. |

### Development and testing

Place the repository in `plugins/retort`. From a configured Discourse test checkout run the following commands.

```sh
bin/rspec plugins/retort/spec
bin/rake 'plugin:qunit[retort]'
```

In the plugin directory run `pnpm install --frozen-lockfile`, `pnpm lint:js` and `pnpm lint:prettier`. The original screenshots in `screenshots/` predate this interface. Layout depends on the site theme.

[Back to top](#retort-for-discourse) · [简体中文](#简体中文)

---

## 简体中文

**本分支默认启用只读模式。** 登录用户可以在有权查看的帖子下看到历史表情回应的数量。Retort 的数据和内置的点赞功能、官方 Discourse Reactions 插件相互独立。两个插件同时启用时可能出现两套按钮。

本项目基于 [xmmdzr/retort-new](https://github.com/xmmdzr/retort-new/tree/99f81f8dcbdd03d654b30338b20503c71b6440d8) 和 [gdpelican/retort](https://github.com/gdpelican/retort/tree/edba09ca765abe1f5a8c72266d67d34108285f7d) 的 `edba09c`，保留原有 MIT 许可、插件名 `retort` 和站点设置。界面使用 Discourse 的 [Glimmer 帖子菜单](https://meta.discourse.org/t/341014) 和内置表情选择器。稳定版及最新版的每次测试结果见 [GitHub Actions](https://github.com/MentalNomad/retort-new/actions/workflows/discourse-plugin.yml)。

### 历史记录与回应归属

- **历史回应** 来自 `post_details` 表中 `extra = 'retort'` 的原始记录。支持键为 `emoji|retort` 的用户名数组，以及键为 `retort_ID`、值为 `username|emoji` 的早期格式。同一数组内完全相同的用户名只计一次。已知表情别名会合并显示，原始键保持不变。格式异常的记录会逐条跳过。找不到表情图片时显示文字。
- **当前回应** 存在安装时新建的 `retort_memberships` 表中。数据库迁移不会改写历史记录。新回应归属于登录账号的用户 ID。改名或重新使用旧用户名不会转移回应。合并账号时保留双方的回应，同一帖子下相同的表情只保留一次。账号匿名化后仍保留原 ID。永久删除账号后解除关联，保留匿名计数。永久删除帖子时会清除该帖的当前回应。
- **导入前**　历史回应与当前回应分开计数。浏览器不会收到用户名，历史回应始终只读。原始用户名仍保留在数据库和备份中，部署前请核对数据保留政策。
- **可见范围**　即使话题已关闭或归档，有权查看帖子的登录用户仍可看到计数。访客看不到回应。隐藏、已删除或禁用分类中的帖子不显示回应。添加或撤销当前回应需要有回帖权限，账号未被禁言，且话题尚未关闭或归档。

### 在自托管站点安装或升级

先备份数据库、上传文件和 `containers/app.yml`，并在隔离的测试站恢复备份。若已安装原版 Retort，**替换原有的安装命令**，确保只有一个 `retort` 插件目录。以下适用于[标准单容器安装](https://meta.discourse.org/t/19157)。在 `/var/discourse/containers/app.yml` 现有的 `hooks.after_code` 中找到 `cd: $home/plugins` 对应的 `cmd`，保留其他插件命令。以下两种安装方式任选一种。

#### 从 GitHub 克隆

当容器构建环境有仓库读取权限时，在上述 `cmd` 列表中添加下列命令。为确保每次构建使用相同版本，建议固定到已验证的提交。请勿把令牌写入仓库 URL 或 `app.yml`。

```yaml
- git clone https://github.com/MentalNomad/retort-new.git retort
```

#### 使用离线包

可在本仓库根目录自行生成包含 `retort/` 顶层目录的安装包。请务必包含数据库迁移所需的 `db` 目录。

```sh
git archive --format=tar.gz --prefix=retort/ -o retort.tar.gz HEAD plugin.rb app assets config db lib LICENSE.md README.md
```

1. 将 `retort.tar.gz` 放到宿主机的 `/var/discourse/shared/standalone/`。标准单容器配置把该目录挂载为容器内的 `/shared`，自定义配置请核对路径。
2. 在上述 `cmd` 列表中添加一行。

   ```yaml
   - tar -xzf /shared/retort.tar.gz
   ```

3. 每次升级时替换离线包，再重建容器。保留压缩包供后续重建使用。

#### 重建和验证

重建会导致短暂停机。先在测试站宿主机运行以下命令。

```sh
cd /var/discourse
./launcher rebuild app
./launcher enter app
```

进入容器后，在 Discourse 根目录运行 `bin/rake retort:audit`。此只读检查会列出跳过的记录 ID、原因以及可显示的历史回应总数。若总数异常或找不到历史回应，请先查明原因。此命令无法确认历史用户的身份或恢复缺失的数据。

1. 在管理后台确认 `retort_enabled`、`enable_emoji` 和 `retort_read_only` 均已启用。检查旧话题、私信、移动端布局、自定义表情和普通点赞。将原始记录 ID、帖子 ID、键和值与备份逐条比对。仅凭页面上的计数无法确认记录完整。
2. 数据核对完成前请保持只读。正式开放写入前，在测试站验证添加、重复请求、多人并发、撤销及账号变更。开放写入后，每篇可回应的帖子底部会显示笑脸按钮。点击按钮选择表情。刷新后确认计数仍在，再点高亮的表情撤销。可在另一浏览器中登录第二个账号检查实时更新。
3. 若需暂停写入，开启 `retort_read_only`。若需停用，在管理后台关闭 `retort_enabled`。两种方式都会保留已保存的回应，账号合并和删除仍会生效。旧版本无法读取新表，且可能改写原始记录。回退前请备份两类数据。

### 可选的一次性导入

请先在隔离的测试站恢复备份。保持 `retort_read_only` 开启，暂停账号变更，并确保旧版 Retort 已停止写入。安装本分支不会自动导入数据。请在容器内的 Discourse 根目录运行以下命令。

1. 运行 `bin/rake retort:import` 预览。核对记录行数、回应总数、重复项、已有回应和预计新增数量。有效记录满足 `entries = duplicates + existing + to_insert + unresolved`。预览不会修改数据。
2. 请私下核查报告中的记录 ID 和原因。导入程序按 Discourse 的用户名规范匹配当前账号。请先确认旧用户名未被他人使用。早期记录中的用户 ID 也须匹配。如果存在格式错误、帖子缺失、用户名无法匹配、用户 ID 冲突、账号创建时间晚于原始记录最后更新时间，或没有任何历史数据，程序会停止整个导入。原始数据保留以供核查。
3. 核对备份和预览后运行 `bin/rake 'retort:import[apply]'`。只有此命令会写入数据。新回应和导入完成标记在同一事务中提交。同一用户在同一帖子上的多个不同表情都会保留，表情别名会合并，已有回应保持不变。导入不会产生点赞事件或通知。
4. **导入时间为估算值。** 新导入回应的 `created_at` 和 `updated_at` 均设为对应帖子创建时间加 **10 分钟**。每条回复使用自己的创建时间。已有回应和今后新增的回应保留实际时间。
5. 刷新页面，核对导入数量并抽查话题。此后 Retort 仅读取 `retort_memberships`。每个表情只显示一个计数，本人选中的表情会高亮，悬停时最多显示两个当前用户名。允许写入后，用户可以撤销导入的本人回应。再次运行导入命令不会重复导入，也不会恢复已撤销的回应。

原始 `post_details` 保持不变。请将 `plugin_store_rows` 中的导入完成标记与回应数据一起保存。如需回退，请在测试站恢复一致的导入前备份。仅清除完成标记可能导致重复计数。

### 主要设置

| 设置名 | 作用 |
| --- | --- |
| `retort_read_only` | 默认开启。服务器禁止添加或撤销回应，界面隐藏表情选择器。原始记录始终只读。 |
| `retort_limited_emoji_set` | 默认关闭，使用站点的完整表情选择器。开启后仅展示允许的表情。 |
| `retort_allowed_emojis` | 限定模式的可选表情，例如 `heart` 和 `+1`。 |
| `retort_allow_multiple_reactions` | 默认开启。关闭后在同一帖子选择新表情只会替换本人当前的选择。 |
| `retort_disabled_categories` | 按分类名称禁用，多个名称以 `\|` 分隔，不区分大小写。 |
| `retort_max_per_day` | 默认每天可添加 50 次，撤销不占用次数。信任级别 2–4 可分别设置倍数。 |

### 开发验证

把本仓库放在 Discourse 的 `plugins/retort` 目录。在已配置测试环境的 Discourse 根目录运行以下命令。

```sh
bin/rspec plugins/retort/spec
bin/rake 'plugin:qunit[retort]'
```

在插件目录可运行 `pnpm install --frozen-lockfile`、`pnpm lint:js` 和 `pnpm lint:prettier`。原版截图保存在 `screenshots/`，实际布局取决于当前 Discourse 主题。

[返回顶部](#retort-for-discourse) · [English](#english)
