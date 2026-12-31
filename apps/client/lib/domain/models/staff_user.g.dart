// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'staff_user.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_StaffUser _$StaffUserFromJson(Map<String, dynamic> json) => _StaffUser(
  id: json['id'] as String,
  employeeCode: json['employeeCode'] as String,
  fullName: json['fullName'] as String,
  title: json['title'] as String,
  departmentId: json['departmentId'] as String,
  role: $enumDecode(_$UserRoleEnumMap, json['role']),
  presence:
      $enumDecodeNullable(_$PresenceStatusEnumMap, json['presence']) ??
      PresenceStatus.offline,
  positionId: json['positionId'] as String?,
  positionCode: json['positionCode'] as String? ?? '',
  positionName: json['positionName'] as String? ?? '',
  positionLevel: (json['positionLevel'] as num?)?.toInt() ?? 100,
  isSuperAdmin: json['isSuperAdmin'] as bool? ?? false,
  totpEnabled: json['totpEnabled'] as bool? ?? false,
  avatarVersion: (json['avatarVersion'] as num?)?.toInt() ?? 0,
  permissions:
      (json['permissions'] as List<dynamic>?)
          ?.map((e) => $enumDecode(_$AppPermissionEnumMap, e))
          .toList() ??
      const <AppPermission>[],
  effectiveVisibilityScope:
      $enumDecodeNullable(
        _$VisibilityScopeEnumMap,
        json['effectiveVisibilityScope'],
      ) ??
      VisibilityScope.sameDepartment,
  visibleDepartmentIds:
      (json['visibleDepartmentIds'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      const <String>[],
);

Map<String, dynamic> _$StaffUserToJson(_StaffUser instance) =>
    <String, dynamic>{
      'id': instance.id,
      'employeeCode': instance.employeeCode,
      'fullName': instance.fullName,
      'title': instance.title,
      'departmentId': instance.departmentId,
      'role': _$UserRoleEnumMap[instance.role]!,
      'presence': _$PresenceStatusEnumMap[instance.presence]!,
      'positionId': instance.positionId,
      'positionCode': instance.positionCode,
      'positionName': instance.positionName,
      'positionLevel': instance.positionLevel,
      'isSuperAdmin': instance.isSuperAdmin,
      'totpEnabled': instance.totpEnabled,
      'avatarVersion': instance.avatarVersion,
      'permissions': instance.permissions
          .map((e) => _$AppPermissionEnumMap[e]!)
          .toList(),
      'effectiveVisibilityScope':
          _$VisibilityScopeEnumMap[instance.effectiveVisibilityScope]!,
      'visibleDepartmentIds': instance.visibleDepartmentIds,
    };

const _$UserRoleEnumMap = {
  UserRole.admin: 'admin',
  UserRole.departmentHead: 'departmentHead',
  UserRole.doctor: 'doctor',
  UserRole.nurse: 'nurse',
  UserRole.staff: 'staff',
};

const _$PresenceStatusEnumMap = {
  PresenceStatus.online: 'online',
  PresenceStatus.onDuty: 'onDuty',
  PresenceStatus.busy: 'busy',
  PresenceStatus.offline: 'offline',
};

const _$AppPermissionEnumMap = {
  AppPermission.usersManage: 'usersManage',
  AppPermission.usersManageAdmin: 'usersManageAdmin',
  AppPermission.departmentsManage: 'departmentsManage',
  AppPermission.positionsManage: 'positionsManage',
  AppPermission.auditView: 'auditView',
  AppPermission.directoryViewAll: 'directoryViewAll',
  AppPermission.chatBroadcastAll: 'chatBroadcastAll',
  AppPermission.chatCreateDeptRoom: 'chatCreateDeptRoom',
  AppPermission.chatCreateGroup: 'chatCreateGroup',
  AppPermission.chatSendUrgent: 'chatSendUrgent',
  AppPermission.dashboardView: 'dashboardView',
  AppPermission.devicesView: 'devicesView',
  AppPermission.devicesControl: 'devicesControl',
  AppPermission.devicesVipOverride: 'devicesVipOverride',
  AppPermission.devicesVipManage: 'devicesVipManage',
  AppPermission.deviceGroupsManage: 'deviceGroupsManage',
  AppPermission.sessionsView: 'sessionsView',
  AppPermission.jobsManage: 'jobsManage',
  AppPermission.packagesManage: 'packagesManage',
  AppPermission.supportManage: 'supportManage',
  AppPermission.itDutyManage: 'itDutyManage',
  AppPermission.tasksManage: 'tasksManage',
  AppPermission.tasksWork: 'tasksWork',
  AppPermission.wallpaperManage: 'wallpaperManage',
  AppPermission.settingsManage: 'settingsManage',
};

const _$VisibilityScopeEnumMap = {
  VisibilityScope.allHospital: 'allHospital',
  VisibilityScope.departmentTree: 'departmentTree',
  VisibilityScope.sameDepartment: 'sameDepartment',
  VisibilityScope.selectedDepartments: 'selectedDepartments',
};
