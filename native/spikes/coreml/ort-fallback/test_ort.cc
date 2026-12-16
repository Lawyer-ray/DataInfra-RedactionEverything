#include <onnxruntime_cxx_api.h>
#include <iostream>
#include <vector>
int main(int argc, char** argv) {
  Ort::Env env(ORT_LOGGING_LEVEL_WARNING, "ort_spike");
  Ort::SessionOptions opts;
  opts.SetIntraOpNumThreads(2);
  Ort::Session session(env, argv[1], opts);
  Ort::AllocatorWithDefaultOptions alloc;
  auto in_name = session.GetInputNameAllocated(0, alloc);
  auto out_name = session.GetOutputNameAllocated(0, alloc);
  std::cout << "input=" << in_name.get() << " output=" << out_name.get() << "\n";
  std::vector<int64_t> shape = {1, 3, 224, 224};
  std::vector<float> data(1*3*224*224, 0.0f);
  Ort::MemoryInfo mem = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
  Ort::Value input = Ort::Value::CreateTensor<float>(mem, data.data(), data.size(), shape.data(), shape.size());
  const char* in_names[] = { in_name.get() };
  const char* out_names[] = { out_name.get() };
  auto out = session.Run(Ort::RunOptions{nullptr}, in_names, &input, 1, out_names, 1);
  auto info = out[0].GetTensorTypeAndShapeInfo();
  std::cout << "output_elems=" << info.GetElementCount() << " first=" << out[0].GetTensorData<float>()[0] << "\n";
  return 0;
}
