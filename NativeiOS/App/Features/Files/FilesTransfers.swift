// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI
import QuickLook

// On-device handoffs use an isolated directory per file; never overwrite the user's documents.
struct DownloadedPanelFile: Identifiable { let id = UUID(); let url: URL }
private final class TransferMeter: NSObject, URLSessionDownloadDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    let progress: @Sendable (Double) -> Void
    init(progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didFinishDownloadingTo location:URL) {}
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didWriteData bytesWritten:Int64,totalBytesWritten:Int64,totalBytesExpectedToWrite:Int64) {
        if totalBytesExpectedToWrite > 0 { progress(Double(totalBytesWritten)/Double(totalBytesExpectedToWrite)) }
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didSendBodyData bytesSent:Int64,totalBytesSent:Int64,totalBytesExpectedToSend:Int64) {
        if totalBytesExpectedToSend > 0 { progress(Double(totalBytesSent)/Double(totalBytesExpectedToSend)) }
    }
    // Never forward signed request headers, including to redirects on a different origin.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
extension FileDesk {
    func upload(_ local: URL, to path: String, overwrite:Bool=false, progress: @escaping @Sendable (Double) -> Void) async throws {
        let scoped = local.startAccessingSecurityScopedResource()
        defer { if scoped { local.stopAccessingSecurityScopedResource() } }
        let name = try FilePaths.leaf(local.lastPathComponent)
        let dir = try FilePaths.absolute(path)
        if !overwrite {try await verifyAvailable(FilePaths.join(dir,name))}
        let attrs = try local.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
        guard attrs.isRegularFile == true, let count = attrs.fileSize else { throw FileDeskError.message("请选择文件，不要选择文件夹。") }
        let chunked = count > FileTransferWire.singleLimit
        let len = chunked ? FileTransferWire.chunkSize : FileTransferWire.singleLimit
        let chunks = max(1, (count / len) + (count % len > 0 ? 1 : 0))
        let handle = try FileHandle(forReadingFrom:local); defer { try? handle.close() }
        for i in 0..<chunks {
            try Task.checkCancellation()
            let expected = min(len,count-i*len)
            let bytes = try handle.read(upToCount:max(1,expected)) ?? Data()
            guard bytes.count == expected else { throw FileDeskError.message("源文件在上传期间发生了变化") }
            let boundary = "MonoDash-" + UUID().uuidString
            let data = try FileTransferWire.multipart(bytes,name:name,directory:dir,index:i,chunks:chunks,chunked:chunked,boundary:boundary,overwrite:overwrite)
            var req = try api.signedRequest("POST", "/api/v2/files/" + (chunked ? "chunkupload" : "upload"))
            req.setValue("multipart/form-data; boundary=\(boundary)",forHTTPHeaderField:"Content-Type")
            let meter = TransferMeter { p in progress((Double(i*len)+min(1,p)*Double(expected))/Double(max(1,count))) }
            let (reply,response) = try await api.session.upload(for:req, from:data, delegate:meter)
            try Task.checkCancellation()
            try FileTransferWire.validate(response,uploadJSON:reply)
        }
        progress(1)
    }
    func download(_ item: PanelFile, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard !item.directory && !item.special else { throw FileDeskError.message("请先将文件夹压缩后下载。") }
        let req = try api.signedRequest("GET","/api/v2/files/download",query:["path":item.path,"operateNode":"local"])
        let (tmp,response) = try await api.session.download(for:req, delegate:TransferMeter(progress:progress))
        try Task.checkCancellation();try FileTransferWire.validate(response)
        // 1Panel may send an error envelope instead of the requested bytes.
        if (response as? HTTPURLResponse)?.value(forHTTPHeaderField:"Content-Disposition") == nil,
           response.mimeType == "application/json", let count = try? tmp.resourceValues(forKeys:[.fileSizeKey]).fileSize, count < 256_000,
           let obj = try? JSONSerialization.jsonObject(with:Data(contentsOf:tmp)) as? [String:Any], let code = obj["code"] as? Int, code != 200, obj["message"] is String {
            throw FileDeskError.message(obj["message"] as? String ?? "下载失败")
        }
        let base = try DownloadShelf.root(api.server.id).appending(path:UUID().uuidString)
        try FileManager.default.createDirectory(at:base,withIntermediateDirectories:true)
        let dest = base.appending(component:try FilePaths.leaf(item.name))
        try FileManager.default.moveItem(at:tmp,to:dest); try FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:dest.path); progress(1); return dest
    }
}
struct PanelQuickLook: UIViewControllerRepresentable {
    let item: URL
    func makeCoordinator() -> Source { Source(item) }
    func makeUIViewController(context:Context) -> QLPreviewController { let q = QLPreviewController(); q.dataSource = context.coordinator; return q }
    func updateUIViewController(_ view:QLPreviewController,context:Context) {}
    final class Source: NSObject, QLPreviewControllerDataSource {
        let url: URL; init(_ url: URL) {self.url=url}
        func numberOfPreviewItems(in controller:QLPreviewController)->Int {1}
        func previewController(_ controller:QLPreviewController,previewItemAt index:Int)->QLPreviewItem {url as NSURL}
    }
}
