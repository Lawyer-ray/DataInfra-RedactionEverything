# 本机版模型来源

实际内容以应用的 Contents/Resources/models 目录为准。开发者可替换模型，分发前请按实际权重另行核验声明和使用条件。

| 组件 | 本次 Apple Silicon 本机版的来源 | 用途 |
| --- | --- | --- |
| HaS 4.0 0.6B Q4 GGUF | [xuanwulab/HaS_4.0_0.6B_GGUF](https://huggingface.co/xuanwulab/HaS_4.0_0.6B_GGUF) | 进程内文本实体识别 |
| PP-DocLayoutV3 ONNX 及其外部权重 | [Bei0001/PP-DocLayoutV3-ONNX](https://huggingface.co/Bei0001/PP-DocLayoutV3-ONNX) | 公章版面定位 |
| PP-LCNet_x1_0_doc_ori | [PaddlePaddle/PP-LCNet_x1_0_doc_ori_onnx](https://huggingface.co/PaddlePaddle/PP-LCNet_x1_0_doc_ori_onnx/tree/7330ab7) | ONNX 转 Core ML，方向检测 |
| YOLO11n 中文签字 | [liberty666/yolo11n-chinese-signature](https://huggingface.co/liberty666/yolo11n-chinese-signature/tree/59433466c2a41b8aff37dacc1a375cc92365a972) | ONNX 权重转 Core ML，签字定位 |

HaS 和版面检测文件的 SHA-256 在 RedactionCore/ModelStore.swift 中。方向及签字由已固定版本的权重转换。本地构建不包含可选的 YOLOWorld。Apple Vision 由系统提供。

签字模型卡标注 MIT，原始 ONNX 的元数据另有 AGPL-3.0 和 [Ultralytics 许可页面](https://ultralytics.com/license) 字样。请保留两项来源说明。本包面向本机验证，未审核对外再分发条件。
