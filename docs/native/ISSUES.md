# ISSUES — 风险与问题登记

| # | 状态 | 严重度 | 描述 | 处置 |
|---|---|---|---|---|
| 1 | open | 高 | 旧文档内存基线 1.64GB 与实测 footprint 5.35GB 不符 | 已用实测口径重定（D-009），HANDOFF 未改、BASELINE §5 记录 |
| 2 | open | 中 | Python oracle 无确定性身份号码规则（regex_pattern 全 null），identity 完全靠 HaS | 原生加 rule 层（D-010）；oracle identity 漏检风险是 oracle 自身问题，原生要超集 |
| 3 | open | 中 | `mac_visual_server` footprint 4.19GB（含 Metal/ONNX/OpenCV），是否所有组件都需要在原生 MVP 常驻 | 按 spike2 结论精简；MVP 必须 visual 检测（公章/签名）常驻，其余按需 |
| 4 | open | 中 | PDFium `FPDFText_SetText` 对 CJK 字体/编码的支持待 spike4 验证 | spike4 在跑 |
| 5 | open | 中 | MLX Swift 集成 vs llama.cpp Swift/C-interop 待 spike3 验证 | spike3 在跑（llama.cpp 优先） |
| 6 | open | 中 | Core ML 转换可行性（PP-DocLayoutV3/YOLO11n/YOLOWorld/PP-LCNet）待 spike2 | spike2 在跑 |
| 7 | open | 低 | `backend/uploads/` 有真实用户上传文件，基准严禁引用 | 已用合成语料（D-013） |
| 8 | open | 低 | Swift `Entity.start/end` 偏移单位需统一（UTF-16） | D-012 已定 |
| 9 | open | 低 | 同机运行其它项目进程（FachuanHybridSystem/Chrome 等）致 load avg 5–6，benchmark 需记录负载并交替复测 | M7 重复测 |
