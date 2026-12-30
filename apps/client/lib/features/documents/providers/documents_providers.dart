import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../data/remote/hospital_api_client.dart';
import '../../../domain/models/document_models.dart';
import '../../../domain/models/message_media_codec.dart';
import '../../auth/providers/auth_providers.dart';
import '../../chat/providers/chat_providers.dart';

enum DocumentViewMode { list, grid }

const String _offlineDocumentsError =
    'Chưa kết nối máy chủ LAN. Vui lòng đăng nhập trực tuyến.';

class DocumentsState {
  const DocumentsState({
    this.quota = const StorageQuotaInfo(),
    this.folders = const <PersonalFolder>[],
    this.documents = const <PersonalDocument>[],
    this.selectedFolderId,
    this.expandedFolderIds = const <String>{},
    this.searchQuery = '',
    this.viewMode = DocumentViewMode.list,
    this.isLoading = false,
    this.isUploading = false,
    this.uploadProgressText,
    this.errorMessage,
  });

  final StorageQuotaInfo quota;
  final List<PersonalFolder> folders;
  final List<PersonalDocument> documents;
  final String? selectedFolderId;
  final Set<String> expandedFolderIds;
  final String searchQuery;
  final DocumentViewMode viewMode;
  final bool isLoading;
  final bool isUploading;
  final String? uploadProgressText;
  final String? errorMessage;

  DocumentsState copyWith({
    StorageQuotaInfo? quota,
    List<PersonalFolder>? folders,
    List<PersonalDocument>? documents,
    String? selectedFolderId,
    bool clearSelectedFolder = false,
    Set<String>? expandedFolderIds,
    String? searchQuery,
    DocumentViewMode? viewMode,
    bool? isLoading,
    bool? isUploading,
    String? uploadProgressText,
    bool clearUploadProgress = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return DocumentsState(
      quota: quota ?? this.quota,
      folders: folders ?? this.folders,
      documents: documents ?? this.documents,
      selectedFolderId: clearSelectedFolder
          ? null
          : (selectedFolderId ?? this.selectedFolderId),
      expandedFolderIds: expandedFolderIds ?? this.expandedFolderIds,
      searchQuery: searchQuery ?? this.searchQuery,
      viewMode: viewMode ?? this.viewMode,
      isLoading: isLoading ?? this.isLoading,
      isUploading: isUploading ?? this.isUploading,
      uploadProgressText: clearUploadProgress
          ? null
          : (uploadProgressText ?? this.uploadProgressText),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  /// Returns the breadcrumb path from root to [folderId] (root itself is omitted).
  List<PersonalFolder> breadcrumbFor(String? folderId) {
    if (folderId == null) return const [];
    final byId = {for (final f in folders) f.id: f};
    final path = <PersonalFolder>[];
    final seen = <String>{};
    String? cur = folderId;
    while (cur != null && seen.add(cur)) {
      final f = byId[cur];
      if (f == null) break;
      path.add(f);
      cur = f.parentId;
    }
    return path.reversed.toList();
  }

  List<PersonalFolder> subfoldersOf(String? parentId) {
    final list = folders.where((f) => f.parentId == parentId).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  List<PersonalDocument> visibleDocuments() {
    final q = searchQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      return documents
          .where((d) => d.name.toLowerCase().contains(q))
          .toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    }
    return documents.where((d) => d.folderId == selectedFolderId).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  List<PersonalDocument> documentsInFolder(String? folderId) {
    return documents.where((d) => d.folderId == folderId).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  Set<String> descendantIdsOf(String folderId) {
    final out = <String>{folderId};
    final queue = <String>[folderId];
    while (queue.isNotEmpty) {
      final cur = queue.removeLast();
      for (final f in folders) {
        if (f.parentId == cur && out.add(f.id)) {
          queue.add(f.id);
        }
      }
    }
    return out;
  }

  int totalFileCountInSubtree(String folderId) {
    final ids = descendantIdsOf(folderId);
    return documents
        .where((d) => d.folderId != null && ids.contains(d.folderId))
        .length;
  }
}

class DocumentsController extends Notifier<DocumentsState> {
  final Map<String, Uint8List> _bytesCache = <String, Uint8List>{};

  @override
  DocumentsState build() {
    final isLive = ref.watch(
      authControllerProvider.select((s) => s.isLiveServerMode),
    );
    if (isLive) {
      Future.microtask(refresh);
      return const DocumentsState(isLoading: true);
    }
    return const DocumentsState();
  }

  void selectFolder(String? folderId) {
    state = state.copyWith(
      selectedFolderId: folderId,
      clearSelectedFolder: folderId == null,
      clearError: true,
    );
  }

  void toggleExpand(String folderId) {
    final next = Set<String>.from(state.expandedFolderIds);
    if (!next.remove(folderId)) {
      next.add(folderId);
    }
    state = state.copyWith(expandedFolderIds: next);
  }

  void expandFolder(String folderId) {
    if (state.expandedFolderIds.contains(folderId)) return;
    state = state.copyWith(
      expandedFolderIds: {...state.expandedFolderIds, folderId},
    );
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void setViewMode(DocumentViewMode mode) {
    state = state.copyWith(viewMode: mode);
  }

  void clearError() {
    state = state.copyWith(clearError: true);
  }

  Future<void> refresh() async {
    final auth = ref.read(authControllerProvider);
    if (!auth.isLiveServerMode || auth.accessToken == null) {
      return;
    }
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final prefs = ref.read(appPreferencesProvider);
      final ws = await ref
          .read(hospitalApiClientProvider)
          .fetchDocumentsWorkspace(
            baseUrl: prefs.lanServerUrl,
            accessToken: auth.accessToken!,
          );
      if (!ref.mounted) return;
      final folderIds = ws.folders.map((f) => f.id).toSet();
      final selectedValid =
          state.selectedFolderId == null ||
          folderIds.contains(state.selectedFolderId);
      state = state.copyWith(
        quota: ws.quota,
        folders: ws.folders,
        documents: ws.documents,
        clearSelectedFolder: !selectedValid,
        isLoading: false,
        clearError: true,
      );
    } on HospitalApiException catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(isLoading: false, errorMessage: err.message);
    } catch (err) {
      if (!ref.mounted) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Không thể tải Tài liệu của tôi: $err',
      );
    }
  }

  Future<({PersonalFolder? folder, String? error})> createFolder({
    String? parentId,
    required String name,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      return (folder: null, error: 'Tên thư mục không được để trống.');
    }

    final auth = ref.read(authControllerProvider);
    if (auth.isLiveServerMode && auth.accessToken != null) {
      try {
        final prefs = ref.read(appPreferencesProvider);
        final created = await ref
            .read(hospitalApiClientProvider)
            .createDocumentFolder(
              baseUrl: prefs.lanServerUrl,
              accessToken: auth.accessToken!,
              parentId: parentId,
              name: trimmed,
            );
        if (!ref.mounted) return (folder: created, error: null);
        final nextExpanded = Set<String>.from(state.expandedFolderIds);
        if (parentId != null) nextExpanded.add(parentId);
        final nextFolders = [...state.folders, created];
        state = state.copyWith(
          folders: nextFolders,
          expandedFolderIds: nextExpanded,
          quota: state.quota.copyWith(folderCount: nextFolders.length),
          clearError: true,
        );
        return (folder: created, error: null);
      } on HospitalApiException catch (err) {
        return (folder: null, error: err.message);
      } catch (err) {
        return (folder: null, error: 'Không thể tạo thư mục: $err');
      }
    }

    return (folder: null, error: _offlineDocumentsError);
  }

  Future<String?> updateFolder({
    required String folderId,
    required String name,
    String? parentId,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 'Tên thư mục không được để trống.';

    final auth = ref.read(authControllerProvider);
    if (auth.isLiveServerMode && auth.accessToken != null) {
      try {
        final prefs = ref.read(appPreferencesProvider);
        final updated = await ref
            .read(hospitalApiClientProvider)
            .updateDocumentFolder(
              baseUrl: prefs.lanServerUrl,
              accessToken: auth.accessToken!,
              folderId: folderId,
              name: trimmed,
              parentId: parentId,
            );
        if (!ref.mounted) return null;
        final nextExpanded = Set<String>.from(state.expandedFolderIds);
        if (parentId != null) nextExpanded.add(parentId);
        state = state.copyWith(
          folders: [
            for (final f in state.folders)
              if (f.id == folderId) updated else f,
          ],
          expandedFolderIds: nextExpanded,
        );
        return null;
      } on HospitalApiException catch (err) {
        return err.message;
      } catch (err) {
        return 'Không thể cập nhật thư mục: $err';
      }
    }

    return _offlineDocumentsError;
  }

  Future<String?> deleteFolder(String folderId) async {
    final auth = ref.read(authControllerProvider);
    final removedIds = state.descendantIdsOf(folderId);
    final selectedRemoved =
        state.selectedFolderId != null &&
        removedIds.contains(state.selectedFolderId);

    if (auth.isLiveServerMode && auth.accessToken != null) {
      try {
        final prefs = ref.read(appPreferencesProvider);
        final quota = await ref
            .read(hospitalApiClientProvider)
            .deleteDocumentFolder(
              baseUrl: prefs.lanServerUrl,
              accessToken: auth.accessToken!,
              folderId: folderId,
            );
        if (!ref.mounted) return null;
        final nextDocs = state.documents
            .where((d) => d.folderId == null || !removedIds.contains(d.folderId))
            .toList();
        final nextFolders =
            state.folders.where((f) => !removedIds.contains(f.id)).toList();
        state = state.copyWith(
          folders: nextFolders,
          documents: nextDocs,
          quota: quota,
          clearSelectedFolder: selectedRemoved,
        );
        return null;
      } on HospitalApiException catch (err) {
        return err.message;
      } catch (err) {
        return 'Không thể xóa thư mục: $err';
      }
    }

    return _offlineDocumentsError;
  }

  Future<({int uploaded, String? error})> uploadFiles(
    List<({String name, Uint8List bytes})> files, {
    String? folderId,
  }) async {
    if (files.isEmpty) return (uploaded: 0, error: null);
    final auth = ref.read(authControllerProvider);
    final prefs = ref.read(appPreferencesProvider);
    final api = ref.read(hospitalApiClientProvider);

    state = state.copyWith(
      isUploading: true,
      uploadProgressText: 'Đang tải lên 0/${files.length} tệp...',
      clearError: true,
    );

    var uploadedCount = 0;
    String? firstError;

    try {
      for (var i = 0; i < files.length; i++) {
        final item = files[i];
        if (!ref.mounted) break;
        state = state.copyWith(
          uploadProgressText:
              'Đang tải lên ${i + 1}/${files.length}: ${item.name}',
        );

        if (item.bytes.isEmpty) {
          firstError ??= 'Tệp "${item.name}" rỗng.';
          continue;
        }
        if (item.bytes.length > kMaxDocumentFileBytes) {
          firstError ??=
              'Tệp "${item.name}" vượt quá giới hạn ${MessageMediaCodec.formatBytes(kMaxDocumentFileBytes)}.';
          continue;
        }

        if (auth.isLiveServerMode && auth.accessToken != null) {
          try {
            final created = await api.uploadDocument(
              baseUrl: prefs.lanServerUrl,
              accessToken: auth.accessToken!,
              folderId: folderId,
              filename: item.name,
              bytes: item.bytes,
            );
            _bytesCache[created.id] = item.bytes;
            uploadedCount++;
            if (ref.mounted) {
              final nextDocs = [created, ...state.documents];
              state = state.copyWith(
                documents: nextDocs,
                quota: state.quota.copyWith(
                  usedBytes: state.quota.usedBytes + created.sizeBytes,
                  fileCount: nextDocs.length,
                ),
              );
            }
          } on HospitalApiException catch (err) {
            firstError ??= err.message;
            if (err.statusCode == 507) break;
          } catch (err) {
            firstError ??= 'Không thể tải "${item.name}": $err';
          }
        } else {
          firstError ??= _offlineDocumentsError;
          break;
        }
      }
    } finally {
      if (ref.mounted) {
        state = state.copyWith(isUploading: false, clearUploadProgress: true);
      }
    }
    return (uploaded: uploadedCount, error: firstError);
  }

  Future<({PersonalDocument? document, String? error})> saveFromAttachment({
    required String attachmentId,
    String? folderId,
    required String filename,
    String? mimeType,
    int? sizeBytes,
    Uint8List? fallbackBytes,
  }) async {
    final auth = ref.read(authControllerProvider);
    if (auth.isLiveServerMode && auth.accessToken != null) {
      try {
        final prefs = ref.read(appPreferencesProvider);
        final saved = await ref
            .read(hospitalApiClientProvider)
            .saveAttachmentToDocuments(
              baseUrl: prefs.lanServerUrl,
              accessToken: auth.accessToken!,
              attachmentId: attachmentId,
              folderId: folderId,
              filename: filename,
            );
        if (!ref.mounted) return (document: saved, error: null);
        final nextDocs = [saved, ...state.documents];
        state = state.copyWith(
          documents: nextDocs,
          quota: state.quota.copyWith(
            usedBytes: state.quota.usedBytes + saved.sizeBytes,
            fileCount: nextDocs.length,
          ),
        );
        return (document: saved, error: null);
      } on HospitalApiException catch (err) {
        return (document: null, error: err.message);
      } catch (err) {
        return (document: null, error: 'Không thể lưu vào Tài liệu: $err');
      }
    }

    return (document: null, error: _offlineDocumentsError);
  }

  Future<String?> updateDocument({
    required String documentId,
    required String name,
    String? folderId,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return 'Tên tệp không được để trống.';

    final auth = ref.read(authControllerProvider);
    if (auth.isLiveServerMode && auth.accessToken != null) {
      try {
        final prefs = ref.read(appPreferencesProvider);
        final updated = await ref
            .read(hospitalApiClientProvider)
            .updateDocument(
              baseUrl: prefs.lanServerUrl,
              accessToken: auth.accessToken!,
              documentId: documentId,
              name: trimmed,
              folderId: folderId,
            );
        if (!ref.mounted) return null;
        state = state.copyWith(
          documents: [
            for (final d in state.documents)
              if (d.id == documentId) updated else d,
          ],
        );
        return null;
      } on HospitalApiException catch (err) {
        return err.message;
      } catch (err) {
        return 'Không thể cập nhật tệp: $err';
      }
    }

    return _offlineDocumentsError;
  }

  Future<String?> deleteDocument(String documentId) async {
    final auth = ref.read(authControllerProvider);
    if (auth.isLiveServerMode && auth.accessToken != null) {
      try {
        final prefs = ref.read(appPreferencesProvider);
        final quota = await ref
            .read(hospitalApiClientProvider)
            .deleteDocument(
              baseUrl: prefs.lanServerUrl,
              accessToken: auth.accessToken!,
              documentId: documentId,
            );
        if (!ref.mounted) return null;
        _bytesCache.remove(documentId);
        final nextDocs =
            state.documents.where((d) => d.id != documentId).toList();
        state = state.copyWith(documents: nextDocs, quota: quota);
        return null;
      } on HospitalApiException catch (err) {
        return err.message;
      } catch (err) {
        return 'Không thể xóa tệp: $err';
      }
    }

    return _offlineDocumentsError;
  }

  Future<Uint8List?> downloadDocumentBytes(String documentId) async {
    final cached = _bytesCache[documentId];
    if (cached != null) return cached;

    final auth = ref.read(authControllerProvider);
    if (!auth.isLiveServerMode || auth.accessToken == null) return null;

    final prefs = ref.read(appPreferencesProvider);
    final bytes = await ref
        .read(hospitalApiClientProvider)
        .downloadDocument(
          baseUrl: prefs.lanServerUrl,
          accessToken: auth.accessToken!,
          documentId: documentId,
        );
    _bytesCache[documentId] = bytes;
    return bytes;
  }

  Future<String?> saveDocumentToDisk(PersonalDocument doc) async {
    final bytes = await downloadDocumentBytes(doc.id);
    if (bytes == null) return null;

    final location = await getSaveLocation(suggestedName: doc.name);
    if (location == null) return null;

    final xfile = XFile.fromData(bytes, name: doc.name, mimeType: doc.mimeType);
    await xfile.saveTo(location.path);
    return location.path;
  }

  Future<DocumentToAttachmentResult?> convertToAttachment(
    String documentId,
  ) async {
    final auth = ref.read(authControllerProvider);
    if (!auth.isLiveServerMode || auth.accessToken == null) {
      return null;
    }

    final prefs = ref.read(appPreferencesProvider);
    return ref
        .read(hospitalApiClientProvider)
        .documentToAttachment(
          baseUrl: prefs.lanServerUrl,
          accessToken: auth.accessToken!,
          documentId: documentId,
        );
  }
}

final documentsProvider =
    NotifierProvider<DocumentsController, DocumentsState>(
      DocumentsController.new,
    );
