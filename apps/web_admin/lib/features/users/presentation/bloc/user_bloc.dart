import 'package:flutter_bloc/flutter_bloc.dart';
import '../../data/models/user_model.dart';
import '../../data/repositories/user_repository.dart';

abstract class UserEvent {}

class UserFetchRequested extends UserEvent {
  final int page;
  final int size;
  final String? keyword;
  final String? username;
  final String? name;
  final String? email;
  final String? status;
  final String? adminStatus;

  UserFetchRequested({
    this.page = 1,
    this.size = 10,
    this.keyword,
    this.username,
    this.name,
    this.email,
    this.status,
    this.adminStatus,
  });
}

class UserDeleteRequested extends UserEvent {
  final List<int> ids;
  final int currentPage;
  final int pageSize;
  final String? keyword;
  final String? status;
  final String? adminStatus;

  UserDeleteRequested({
    required this.ids,
    required this.currentPage,
    this.pageSize = 10,
    this.keyword,
    this.status,
    this.adminStatus,
  });
}

abstract class UserState {}

class UserInitial extends UserState {}

class UserLoading extends UserState {}

class UserLoaded extends UserState {
  final List<UserModel> users;
  final int total;
  final int currentPage;
  final int pageSize;
  final String keyword;
  final String status;
  final String adminStatus;

  UserLoaded({
    required this.users,
    required this.total,
    required this.currentPage,
    required this.pageSize,
    this.keyword = '',
    this.status = '',
    this.adminStatus = '',
  });

  int get totalPages =>
      (total / pageSize).ceil() > 0 ? (total / pageSize).ceil() : 1;
}

class UserError extends UserState {
  final String message;
  UserError(this.message);
}

class UserBloc extends Bloc<UserEvent, UserState> {
  final UserRepository _repository;

  UserBloc(this._repository) : super(UserInitial()) {
    on<UserFetchRequested>(_onFetchRequested);
    on<UserDeleteRequested>(_onDeleteRequested);
  }

  Future<void> _onFetchRequested(
      UserFetchRequested event, Emitter<UserState> emit) async {
    emit(UserLoading());
    try {
      final res = await _repository.getUsers(
        current: event.page,
        size: event.size,
        keyword: event.keyword,
        username: event.username,
        name: event.name,
        email: event.email,
        status: event.status,
        adminStatus: event.adminStatus,
      );
      emit(UserLoaded(
        users: res.records,
        total: res.total,
        currentPage: event.page,
        pageSize: event.size,
        keyword: event.keyword ?? '',
        status: event.status ?? '',
        adminStatus: event.adminStatus ?? '',
      ));
    } catch (e) {
      emit(UserError(e.toString()));
    }
  }

  Future<void> _onDeleteRequested(
      UserDeleteRequested event, Emitter<UserState> emit) async {
    try {
      await _repository.deleteUsers(event.ids);
      add(UserFetchRequested(
        page: event.currentPage,
        size: event.pageSize,
        keyword: event.keyword,
        status: event.status,
        adminStatus: event.adminStatus,
      ));
    } catch (e) {
      emit(UserError(e.toString()));
    }
  }
}
