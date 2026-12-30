import 'package:equatable/equatable.dart';
import '../../../../../core/utils/vietnamese_utils.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/protocol/bvdkkh_remote_protocol.dart';
import '../../../data/services/file_transfer_service.dart';

class FileTransferState extends Equatable {
  final String currentPath;
  final List<BvdkkhFileEntry> entries;
  final List<String> history;
  final bool isLoading;
  final String? errorMessage;
  final Map<int, FileTransferProgress> activeTransfers;
  final String searchQuery;

  const FileTransferState({
    this.currentPath = r'C:\',
    this.entries = const [],
    this.history = const [r'C:\'],
    this.isLoading = false,
    this.errorMessage,
    this.activeTransfers = const {},
    this.searchQuery = '',
  });

  List<BvdkkhFileEntry> get filteredEntries {
    if (searchQuery.trim().isEmpty) return entries;
    return entries
        .where((e) => VietnameseUtils.match(e.name, searchQuery))
        .toList();
  }

  FileTransferState copyWith({
    String? currentPath,
    List<BvdkkhFileEntry>? entries,
    List<String>? history,
    bool? isLoading,
    String? errorMessage,
    Map<int, FileTransferProgress>? activeTransfers,
    String? searchQuery,
    bool clearError = false,
  }) {
    return FileTransferState(
      currentPath: currentPath ?? this.currentPath,
      entries: entries ?? this.entries,
      history: history ?? this.history,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      activeTransfers: activeTransfers ?? this.activeTransfers,
      searchQuery: searchQuery ?? this.searchQuery,
    );
  }

  @override
  List<Object?> get props => [
        currentPath,
        entries,
        history,
        isLoading,
        errorMessage,
        activeTransfers,
        searchQuery,
      ];
}
