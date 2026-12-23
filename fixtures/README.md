# 识图测试素材

- `expected_timetable.json`：交接时从桌面复制进来的标准解析结果，包含
  20 条课程、`2026-2027年第1学期`、`2026-09-07` 至 `2027-01-24`、
  共 20 周和默认节次时间表，作为识图与时间自动填充的验收基准。
- `timetable_26营养中外2.jpg`：**交接时未能找到**，用户确认暂时无法提供。
  请把原图放到本目录后运行：

  ```powershell
  Copy-Item -Recurse -Force fixtures, test, lib, tool, pubspec.yaml work\verify\
  cd work\verify
  flutter test --no-pub
  ```

  当前 `test/timetable_image_parser_expected_test.dart` 用
  `expected_timetable.json` 反向生成两种合成 OCR 文字框版式（单行记录、
  逐字段多行）来验证解析规则；拿到真实截图后还需要补一次
  “Vision OCR 原始框 → 20 条课程”的真机/模拟器验收，不能把合成测试
  等同于真实图片验收。
