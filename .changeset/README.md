# Changesets

本仓库使用 [moonset](https://github.com/unmbt/moonset) 统一管理 MoonBit 模块（`moonbit:unmbt/moontide`）与 npm 包（`npm:@unmbt/moontide`）的版本、Changelog 与跨生态发布。

## 记录变更

```bash
# 交互式新增 changeset
moonset add

# 或非交互式记录（混合模式下须使用完整 UnitId）
moonset add --package moonbit:unmbt/moontide --type minor --summary "实现 Milestone 1 DSL 解析器"
```

## 预览与发布

```bash
moonset status --verbose
moonset publish-plan --pretty
moonset version --dry-run
```

> 两者已在 `.changeset/config.json` 中配置为 `fixed` 同步版本组及 `build` bridge；更新 `moonbit:unmbt/moontide` 时将自动联动 `npm:@unmbt/moontide`。
