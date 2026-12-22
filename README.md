# AI-Driver · Git 历史备份

开发源码见 [main](https://github.com/jzdlsT/AI-Driver)。本分支保存独立仓库的完整历史。下载 AI-Driver.bundle 后执行以下命令恢复到新目录。

```sh
git clone AI-Driver.bundle AI-Driver-restored
git -C AI-Driver-restored fsck --full
git -C AI-Driver-restored branch -a
git -C AI-Driver-restored tag
```

本次备份含 50 个提交、main 与 experiment/m1-feasibility 两个分支，以及 v0.4.3、v0.4.4、v0.4.5 三个附注标签。

- main 提交 `3295b74a568e729f70dc58402a9aa46e5aa526a1`
- Git bundle 文件对象 `c01bebeba6f35a51fc7d1a290fd055eb3e609f8b`
