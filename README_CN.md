# MoonLeaf

[English](README.md)

> **核心库 · 保守 OOXML Alpha 阶段。** 详细的格式矩阵、压缩包限额、宿主边界和发布门禁见 [产品契约](docs/PRODUCT_CONTRACT.md)。

MoonLeaf 是纯 MoonBit 编写的跨平台文档核心库，用来预览 PDF 和 Office 文档，也支持范围明确、结果可校验的 OOXML 轻量编辑。各层分工见 [职责与可测性说明](docs/RESPONSIBILITY_AND_TESTABILITY.md)。

## 格式支持

| 格式 | 预览范围 | 轻量编辑与导出 |
| --- | --- | --- |
| `.docx` | 段落、标题、列表、表格、样式、嵌入图片、批注、公式结构 | `w:t` 精准替换、单处定向纠错、正文表格抽取 |
| `.xlsx` | 工作表、常见单元格值、公式、样式、合并区域 | 单元格内联文本写入、整行整列增删、排序、行样式复制、导出 CSV |
| `.xls` | 未加密 BIFF8 标量工作表、共享字符串、缓存数值公式 | 只读，支持导出指定工作表为 CSV |
| `.csv` / `.tsv` | 带引号字段及换行的有界 UTF-8 表格 | 解析、序列化、整列增删、区域粘贴、审阅工作流 |
| `.pptx` | 幻灯片顺序、尺寸、文本、形状、图片、变换矩阵 | `a:t` 精准替换、定向纠错、大纲和表格导出 |
| `.pdf` | 按页输出的 Markdown 文本提取、按需页面显示列表 | 只读 |

## 定位和边界

MoonLeaf 不打算做成桌面办公软件。编辑操作每次都产出独立新包，未识别的 OPC 部件原样保留，工作流默认走另存为副本，防止暂未支持的特性在保存时丢失。

库内代码只管 ZIP/OPC 容器解析、路径安全检查、中立场景输出、保守读写以及另存副本后的重开验证。界面交互、文件权限、复杂排版、公式重算、宏、数字签名、动画切换和协同编辑都放在库外。

OOXML 和 CSV 模块支持编译到 native、JavaScript、Wasm、Wasm-GC 四个目标。PDF 文本提取依赖 `moonbitlang/pdflite`，支持 native、JavaScript、Wasm-GC。渲染侧直接读取 `vectie/moonleaf/scene` 里的中立结构，Rabbita 等前端框架由 MoonDesk 或其他宿主自行集成。

## 目录结构

- `xml`：宽容命名空间的 XML DOM、解析器和序列化器
- `opc`：ZIP/OPC 读写、关系解析、路径安全校验，保留未知部件
- `scene`：供界面层消费的中立文档结构
- `csv`：有界分隔符表格解析，可投影为工作簿场景
- `docx`、`xlsx`、`pptx`、`xls`：各格式读取器和保守编辑器
- `pdf_text`：调用 `moonbitlang/pdflite` 按页抽取 PDF 文本
- `pdf_view`：生成画布可用的页面显示列表，含矢量路径、定位文字、嵌入图像
- `render`：原生 DOCX 转 PDF 字节流输出
- 根包（`moonleaf`）：按文件名分发预览器，托管编辑会话

## 主要接口

### 预览入口和编辑会话

`@moonleaf.open` 按文件名识别格式并返回场景结构。宿主需要收紧限额时，改调 `@moonleaf.open_with_policy(filename, bytes, policy)`。

针对 DOCX、XLSX、PPTX 的编辑，用 `@moonleaf.open_session` 或 `@moonleaf.open_session_with_policy` 打开会话，所选安全策略会一路沿用到保存重开步骤。`DocumentSession::capabilities()` 说明当前格式允许哪些操作。`scene()`、`diagnostics()`、`VerifiedDocumentCopy::bytes()` 都返回防御性拷贝，外部改写数组不会影响会话内部数据。

修改成功后 `revision` 递增，`is_dirty()` 置为真。如果 `find == replacement`，DOCX 和 PPTX 的文本替换直接返回原会话，不去碰原始 XML 编码。失败的编辑不会污染原会话或已保存字节。调用 `save_as_copy()` 会先序列化，再按策略重新打开并渲染，确认无误后返回副本。

### DOCX 预览、纠错和抽表

`@docx.display_document(pkg)` 输出 `moonleaf.docx.display.v1` 流式视图，包含段落索引、样式、合并跨度、嵌入图片、批注和公式树。

`@docx.preview_document` 保留多级列表编号和排版参数。运行 `moon run --target js cmd/preview -- preview-docx FILE.docx` 会生成 `moonleaf.docx-preview.v1` JSON 布局，供 PaiWork 等宿主使用。原文一律作为纯数据返回，宿主拼装 HTML 前要自行转义。

Word 正文表格抽取工具在 `cmd/docx-table`，可输出 CSV、JSON 或纯文本 XLSX，用法见 [DOCX 表格导入](docs/DOCX_TABLES.md)。单处文本定向修正见 [定向 DOCX 纠错](docs/TARGETED_DOCX.md)。

### XLSX 编辑、对比和导出

`@xlsx.create` 可生成单工作表文件。`@xlsx.set_cell_text` 向非公式、非合并从属单元格写入内联文本。

对结构简单的工作表，可用 `@xlsx.insert_sheet_columns`、`delete_sheet_columns` 增删整列，或用 `sort_sheet_rows` 按列稳定排序。工作表一旦含公式、定义名称、合并区域或锚定对象，这类操作会直接拒绝，避免引用失效。

`@xlsx.copy_sheet_row_styles` 在同一工作表的已有行之间复制样式。`@xlsx.set_number_format_places_range` 调整数值、百分比、货币的显示小数位（0 到 6 位），不动原始数值。`moonleaf-preview export-sheet-csv` 导出指定工作表为 UTF-8 BOM CSV，公式表达式转成受保护文本。

命令行工具方面，`cmd/xlsx-compare` 负责只读比对原表和客户副本（[工作簿对比](docs/COMPARE_WORKBOOKS.md)），`cmd/xlsx-edit` 执行多工作表精确文本修正（[工作簿文本纠错](docs/CORRECT_WORKBOOK_TEXT.md)），`cmd/xlsx-named-table` 按名称导出结构化 Excel 表格（[命名 Excel 表格](docs/NAMED_XLSX_TABLES.md)）。

### PPTX 和 PDF

`@pptx.replace_text` 只替换文字内容完全一致的 `a:t` 节点。`cmd/pptx-edit` 按源摘要精准改写单条文本（[定向 PPTX 纠错](docs/TARGETED_PPTX.md)），`cmd/pptx-outline` 导出幻灯片大纲和演讲备注（[演示文稿大纲](docs/PRESENTATION_OUTLINE.md)）。

`@pdf_text.extract` 和 `pdf_text.extract_with_details` 按页提取文本，并保留校验和告警、页数限制等元数据（[PDF 文本提取](docs/PDF_TEXT_EXTRACTION.md)）。`@pdf_view.open(bytes)` 暴露 `page_count()` 和 `display_page(number)`，支持未加密、不超过 32 MiB 且在 4096 页以内的 PDF 交互预览。

### 表格查询和审阅流程

`@csv.parse`、`Table::serialize`、`insert_columns`、`delete_columns`、`set_cells_text` 覆盖了有界 CSV/TSV 的常见读写和区域粘贴。

仓库还附带定长文本、Markdown 管道表、嵌套 JSON 明细、透视、逆透视，以及 CSV/TSV 分批审阅、合并、重基、脱敏副本等工具，详细列表见 [文档索引](docs/README.md)。

## 安全限制

所有公开打开接口默认启用 `ArchivePolicy`。解压前先检查 ZIP 中央目录元数据，限制压缩包大小、条目数量、单条及总解压体积、压缩比、路径深度、路径长度，拦截重复路径和别名路径。解压时强制校验每条记录的 CRC，并核对解出的文件名和字节数是否匹配预检结果。

这层防护只覆盖内存中的 ZIP/OPC 资源限额和完整性校验，不是通用恶意文档沙箱。宏、数字签名、加密文件、外部关系、嵌入式活动内容以及未支持的语义特性都不在安全承诺范围内。详情参阅 [归档安全说明](docs/ARCHIVE_SECURITY.md) 和 [部件保留矩阵](docs/PRESERVATION_MATRIX.md)。

## 开发和验证

在仓库根目录执行：

```bash
moon check --target all
moon test --target all
moon info
moon fmt
```

## 参考文档

- [产品契约](docs/PRODUCT_CONTRACT.md)
- [职责与可测性说明](docs/RESPONSIBILITY_AND_TESTABILITY.md)
- [归档安全说明](docs/ARCHIVE_SECURITY.md)
- [部件保留矩阵](docs/PRESERVATION_MATRIX.md)
- [文档索引](docs/README.md)

## 许可证

采用 Apache-2.0 许可证，详见 `LICENSE` 和 `NOTICE`。
