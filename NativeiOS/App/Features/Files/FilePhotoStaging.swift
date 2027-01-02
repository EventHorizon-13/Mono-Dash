// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI
import PhotosUI
import CoreTransferable
import UniformTypeIdentifiers

struct FileUploadDraft:Identifiable {
    let id: UUID
    let urls: [URL]
    let destination: String
    let cleanupRoot: URL?
    init(urls: [URL], destination: String, cleanupRoot: URL?) {
        self.id = UUID()
        self.urls = urls
        self.destination = destination
        self.cleanupRoot = cleanupRoot
    }
}
private struct StagedPhoto:Transferable {
    let url:URL
    static var transferRepresentation:some TransferRepresentation {
        FileRepresentation(importedContentType:.image) {received in
            let folder=URL.temporaryDirectory.appending(path:"mono-photo-"+UUID().uuidString)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let target=folder.appending(component:received.file.lastPathComponent)
            do{try FileManager.default.copyItem(at:received.file,to:target);return StagedPhoto(url:target)}
            catch{try? FileManager.default.removeItem(at:folder);throw error}
        }
    }
}
enum FilePhotoStaging {
    static func prepare(_ items:[PhotosPickerItem],destination:String)async throws->FileUploadDraft {
        let root=URL.temporaryDirectory.appending(path:"mono-upload-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        var urls=[URL]()
        do {
            for item in items {
                try Task.checkCancellation()
                guard let photo=try await item.loadTransferable(type:StagedPhoto.self) else{throw FileDeskError.message("无法读取某张照片，请确认 iCloud 照片已下载。")}
                defer{try? FileManager.default.removeItem(at:photo.url.deletingLastPathComponent())}
                let folder=root.appending(path:UUID().uuidString);try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                var name=photo.url.lastPathComponent
                if photo.url.pathExtension.isEmpty,let ext=item.supportedContentTypes.first?.preferredFilenameExtension {name += "."+ext}
                let target=folder.appending(component:try FilePaths.leaf(name))
                try FileManager.default.moveItem(at:photo.url,to:target);try FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:target.path);urls.append(target)
            }
            return FileUploadDraft(urls:urls,destination:destination,cleanupRoot:root)
        }catch {try? FileManager.default.removeItem(at:root);throw error}
    }
}
struct FileUploadConfirm:View {
    let draft:FileUploadDraft,onStart:(Bool)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var overwrite=false
    @State private var submitted=false
    @State private var confirm=false
    var body:some View {
        NavigationStack {
            List {
                Section("上传到"){Text(draft.destination).font(.subheadline.monospaced())}
                Section("准备上传"){ForEach(draft.urls,id:\.self){url in Label(url.lastPathComponent,image: MonoIcon.file.asset)}}
                Section {
                    Toggle("覆盖同名文件",isOn:$overwrite)
                }footer:{Text(overwrite ? "将替换服务器上指定目录的同名文件。":"如果已存在同名文件，本次传输不会覆盖。")}
            }.navigationTitle("上传文件").navigationBarTitleDisplayMode(.inline).toolbar {
                ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button("开始上传"){if overwrite {confirm=true}else{start()}}}
            }.confirmationDialog("确认覆盖同名文件？",isPresented:$confirm,titleVisibility:.visible){Button("上传并覆盖",role:.destructive){start()};Button("取消",role:.cancel){}}
        }.onDisappear{if !submitted,let root=draft.cleanupRoot{try? FileManager.default.removeItem(at:root)}}
    }
    private func start(){submitted=true;dismiss();onStart(overwrite)}
}
