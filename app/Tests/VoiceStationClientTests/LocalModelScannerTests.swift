import Foundation
import Testing
@testable import VoiceStationClient
@testable import VoiceStationCore

private func makeSparseFile(at url: URL, sizeBytes: UInt64) throws {
    FileManager.default.createFile(atPath: url.path, contents: Data())
    let fh = try FileHandle(forWritingTo: url)
    try fh.truncate(atOffset: sizeBytes)
    try fh.close()
}

@Test func localModelScannerFindsDirectMLXFolderAndPairedGGUFsAndSplitModels() throws {
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.appendingPathComponent("vs-scanner-test-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }

    // 1. Direct single MLX model folder selected by user
    let mlxDir = tmp.appendingPathComponent("Qwen2.5-VL-7B-Instruct-4bit", isDirectory: true)
    try fm.createDirectory(at: mlxDir, withIntermediateDirectories: true)
    let cfg = """
    {"architectures": ["Qwen2_5_VLForConditionalGeneration"], "vision_config": {"depth": 24}, "quantization": {"bits": 4}}
    """
    try Data(cfg.utf8).write(to: mlxDir.appendingPathComponent("config.json"))
    try Data("{}".utf8).write(to: mlxDir.appendingPathComponent("tokenizer.json"))
    try makeSparseFile(at: mlxDir.appendingPathComponent("model.safetensors"), sizeBytes: 25 * 1024 * 1024)

    // 2. Library folder with a VLM GGUF + mmproj + split GGUF
    let libDir = tmp.appendingPathComponent("MyGGUFs", isDirectory: true)
    let vlmSub = libDir.appendingPathComponent("QwenVL", isDirectory: true)
    let splitSub = libDir.appendingPathComponent("BigSplit", isDirectory: true)
    try fm.createDirectory(at: vlmSub, withIntermediateDirectories: true)
    try fm.createDirectory(at: splitSub, withIntermediateDirectories: true)

    try makeSparseFile(at: vlmSub.appendingPathComponent("Qwen2.5-VL-7B-Q4_K_M.gguf"), sizeBytes: 30 * 1024 * 1024)
    try makeSparseFile(at: vlmSub.appendingPathComponent("mmproj-Qwen2.5-VL-7B-f16.gguf"), sizeBytes: 12 * 1024 * 1024)

    try makeSparseFile(at: splitSub.appendingPathComponent("Llama-3-70B-Q4_K_M-00001-of-00002.gguf"), sizeBytes: 20 * 1024 * 1024)
    try makeSparseFile(at: splitSub.appendingPathComponent("Llama-3-70B-Q4_K_M-00002-of-00002.gguf"), sizeBytes: 22 * 1024 * 1024)

    // Disable all built-in system sources so the test checks only our synthetic temp folders cleanly
    let disabled = LocalModelSource.allCases
        .filter { $0 != .downloads && $0 != .custom }
        .map(\.rawValue)
    let settings = LocalRuntimeSettings(
        downloadDir: tmp.appendingPathComponent("empty-downloads").path,
        extraFolders: [mlxDir.path, libDir.path],
        disabledSources: disabled
    )

    let scan = LocalModelScanner.scan(settings: settings)
    #expect(scan.models.count == 3)

    let mlx = try #require(scan.models.first { $0.format == .mlx })
    #expect(mlx.path == mlxDir.path)
    #expect(mlx.isVision)
    #expect(mlx.quantization == "4BIT")
    #expect(mlx.source == .custom)

    let vlmGGUF = try #require(scan.models.first { $0.displayName.contains("Qwen2.5-VL") && $0.format == .gguf })
    #expect(vlmGGUF.isVision)
    #expect(vlmGGUF.mmprojPath?.hasSuffix("mmproj-Qwen2.5-VL-7B-f16.gguf") == true)
    #expect(vlmGGUF.quantization == "Q4_K_M")

    let splitGGUF = try #require(scan.models.first { $0.displayName.contains("Llama-3-70B") })
    #expect(splitGGUF.sizeBytes == 42 * 1024 * 1024)
}

@Test func localEngineSupervisorAllocatesFreeLoopbackPort() throws {
    let port = try #require(LocalEngineSupervisor.findFreeLoopbackPort())
    #expect(port > 1024 && port <= 65535)
}

@Test func providerClientParsesOpenAIAndGeminiModelResponses() {
    let openAIJSON = """
    {"data": [{"id": "gpt-4o-mini"}, {"id": "anthropic/claude-haiku-5.5", "context_length": 200000, "architecture": {"input_modalities": ["text", "image"]}}]}
    """
    let parsedOpenAI = ProviderClient.parseModelsResponse(data: Data(openAIJSON.utf8), kind: .openaiCompat)
    #expect(parsedOpenAI.count == 2)
    let claude = parsedOpenAI.first { $0.id == "anthropic/claude-haiku-5.5" }
    #expect(claude?.contextLength == 200000)
    #expect(claude?.vision == true)

    let geminiJSON = """
    {"models": [
      {"name": "models/gemini-2.5-flash", "displayName": "Gemini 2.5 Flash", "inputTokenLimit": 1048576, "supportedGenerationMethods": ["generateContent"]},
      {"name": "models/embedding-001", "supportedGenerationMethods": ["embedContent"]}
    ]}
    """
    let parsedGemini = ProviderClient.parseModelsResponse(data: Data(geminiJSON.utf8), kind: .gemini)
    #expect(parsedGemini.count == 1)
    #expect(parsedGemini[0].id == "gemini-2.5-flash")
    #expect(parsedGemini[0].contextLength == 1048576)
}

@Test func huggingFaceNormalizesRepoInput() {
    #expect(HuggingFaceClient.normalizeRepoID("mlx-community/Qwen2.5-VL-7B-Instruct-4bit") == "mlx-community/Qwen2.5-VL-7B-Instruct-4bit")
    #expect(HuggingFaceClient.normalizeRepoID("https://huggingface.co/bartowski/Qwen2.5-7B-Instruct-GGUF/tree/main") == "bartowski/Qwen2.5-7B-Instruct-GGUF")
    #expect(HuggingFaceClient.normalizeRepoID("invalid") == nil)
}
