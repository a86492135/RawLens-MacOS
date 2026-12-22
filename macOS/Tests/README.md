# macOS 回归测试

在 Apple Silicon Mac 上，从仓库根目录运行以下命令。

```sh
bash macOS/Tests/run.sh
```

脚本会在 `macOS/.build/fixtures` 中生成合成 DNG 样片，检查方向、显影、增益、直方图、任务取消、缩略图和选片标记。标记测试使用临时文件。

如需比较 CPU 显影的输出像素和直方图，请参阅[性能验证说明](../README.md)。
