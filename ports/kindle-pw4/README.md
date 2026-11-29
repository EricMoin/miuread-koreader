# Kindle Paperwhite 4 启动优化补丁

这两份补丁可以独立使用。觅阅插件需从本仓库单独安装，将 `miuread.koplugin` 放进 KOReader 的 `plugins/` 目录。

| 补丁 | 适用版本 | 改动 |
| --- | --- | --- |
| `koreader-v2026.07.1.patch` | KOReader KindleHF v2026.07.1，针对 PW4 固件 5.18.1 测试 | 启动时预读首页所需资源，优化屏幕内容的保存与恢复。在满足设备、固件及内存条件时保留已运行的 `stored` 和 `rcm`，配合觅阅延后生成首次被遮住的文件列表封面。 |
| `weread-v1.7.1.patch` | finlater 的独立 WeRead 插件 v1.7.1 | 首次打开展示想法的弹窗时才初始化字体。适用于已安装 `plugins/weread.koplugin` 的用户。 |

在电脑上解压对应版本的 KOReader 发布包，进入含有 `koreader.sh` 和 `plugins/` 的 `koreader` 目录。若要应用 WeRead 补丁，先把该插件 v1.7.1 解压到 `plugins/weread.koplugin/`。将下面两处示例路径换成自己的绝对路径。

```sh
cd "/path/to/extracted/koreader"
patch_dir="/path/to/miuread-koreader/ports/kindle-pw4"
```

应用 KOReader 补丁前先检查版本和文件是否匹配。

```sh
git apply --check "$patch_dir/koreader-v2026.07.1.patch" &&
    git apply "$patch_dir/koreader-v2026.07.1.patch"
```

需要优化独立 WeRead 插件时，在同一目录执行以下命令。

```sh
git apply --check "$patch_dir/weread-v1.7.1.patch" &&
    git apply "$patch_dir/weread-v1.7.1.patch"
```

补丁分别基于 [KOReader v2026.07.1](https://github.com/koreader/koreader/tree/v2026.07.1) 和 [WeRead v1.7.1](https://github.com/finlater/weread.koplugin/tree/v1.7.1)，按上游的 GNU Affero General Public License v3.0 分发。[KOReader 许可证](https://github.com/koreader/koreader/blob/v2026.07.1/COPYING) · [WeRead 许可证](https://github.com/finlater/weread.koplugin/blob/v1.7.1/LICENSE)
