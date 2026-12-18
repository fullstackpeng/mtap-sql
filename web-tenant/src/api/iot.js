import { http } from '@/utils/http';

export function listGateways(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/iot/gateways`);
}
export function createGateway(tenantId, payload) {
    return http.post(`/tenant/tenants/${tenantId}/iot/gateways`, payload);
}
export function updateGateway(tenantId, gatewayId, payload) {
    return http.patch(`/tenant/tenants/${tenantId}/iot/gateways/${gatewayId}`, payload);
}
export function issueEnrollmentCode(tenantId, gatewayId, version) {
    return http.post(`/tenant/tenants/${tenantId}/iot/gateways/${gatewayId}/enrollment-code`, {
        version,
    });
}
export function revokeGatewayToken(tenantId, gatewayId, version) {
    return http.post(`/tenant/tenants/${tenantId}/iot/gateways/${gatewayId}/revoke-token`, {
        version,
    });
}
export function deleteGateway(tenantId, gatewayId, version) {
    return http.delete(`/tenant/tenants/${tenantId}/iot/gateways/${gatewayId}`, {
        params: { version },
    });
}

export function listDevices(tenantId, params = {}) {
    return http.get(`/tenant/tenants/${tenantId}/iot/devices`, { params });
}
export function getDevice(tenantId, deviceId) {
    return http.get(`/tenant/tenants/${tenantId}/iot/devices/${deviceId}`);
}
export function createDevice(tenantId, payload) {
    return http.post(`/tenant/tenants/${tenantId}/iot/devices`, payload);
}
export function updateDevice(tenantId, deviceId, payload) {
    return http.patch(`/tenant/tenants/${tenantId}/iot/devices/${deviceId}`, payload);
}
export function deleteDevice(tenantId, deviceId, version) {
    return http.delete(`/tenant/tenants/${tenantId}/iot/devices/${deviceId}`, {
        params: { version },
    });
}

export function createEndpoint(tenantId, deviceId, payload) {
    return http.post(`/tenant/tenants/${tenantId}/iot/devices/${deviceId}/endpoints`, payload);
}
export function updateEndpoint(tenantId, endpointId, payload) {
    return http.patch(`/tenant/tenants/${tenantId}/iot/endpoints/${endpointId}`, payload);
}
export function deleteEndpoint(tenantId, endpointId, version) {
    return http.delete(`/tenant/tenants/${tenantId}/iot/endpoints/${endpointId}`, {
        params: { version },
    });
}

export function createPoint(tenantId, endpointId, payload) {
    return http.post(`/tenant/tenants/${tenantId}/iot/endpoints/${endpointId}/points`, payload);
}
export function updatePoint(tenantId, pointId, payload) {
    return http.patch(`/tenant/tenants/${tenantId}/iot/points/${pointId}`, payload);
}
export function deletePoint(tenantId, pointId, version) {
    return http.delete(`/tenant/tenants/${tenantId}/iot/points/${pointId}`, {
        params: { version },
    });
}

export function listValues(tenantId, params = {}) {
    return http.get(`/tenant/tenants/${tenantId}/iot/values`, { params });
}

export function listTags(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/iot/tags`);
}
export function createTagDimension(tenantId, payload) {
    return http.post(`/tenant/tenants/${tenantId}/iot/tag-dimensions`, payload);
}
export function updateTagDimension(tenantId, dimensionId, payload) {
    return http.patch(`/tenant/tenants/${tenantId}/iot/tag-dimensions/${dimensionId}`, payload);
}
export function deleteTagDimension(tenantId, dimensionId, version) {
    return http.delete(`/tenant/tenants/${tenantId}/iot/tag-dimensions/${dimensionId}`, {
        params: { version },
    });
}
export function createTagOption(tenantId, dimensionId, payload) {
    return http.post(
        `/tenant/tenants/${tenantId}/iot/tag-dimensions/${dimensionId}/options`,
        payload,
    );
}
export function updateTagOption(tenantId, optionId, payload) {
    return http.patch(`/tenant/tenants/${tenantId}/iot/tag-options/${optionId}`, payload);
}
export function deleteTagOption(tenantId, optionId, version) {
    return http.delete(`/tenant/tenants/${tenantId}/iot/tag-options/${optionId}`, {
        params: { version },
    });
}
export function setDeviceTags(tenantId, deviceId, tagIds) {
    return http.put(`/tenant/tenants/${tenantId}/iot/devices/${deviceId}/tags`, {
        tag_ids: tagIds,
    });
}

export function listProcessingPoints(tenantId, params = {}) {
    return http.get(`/tenant/tenants/${tenantId}/iot/processing-points`, { params });
}
export function createVirtualPoint(tenantId, payload) {
    return http.post(`/tenant/tenants/${tenantId}/iot/processing-points`, payload);
}
export function updateVirtualPoint(tenantId, pointId, payload) {
    return http.patch(`/tenant/tenants/${tenantId}/iot/processing-points/${pointId}`, payload);
}
export function deleteVirtualPoint(tenantId, pointId, version) {
    return http.delete(`/tenant/tenants/${tenantId}/iot/processing-points/${pointId}`, {
        params: { version },
    });
}

export function listAlertRules(tenantId) {
    return http.get(`/tenant/tenants/${tenantId}/iot/alert-rules`);
}
export function createAlertRule(tenantId, payload) {
    return http.post(`/tenant/tenants/${tenantId}/iot/alert-rules`, payload);
}
export function updateAlertRule(tenantId, ruleId, payload) {
    return http.patch(`/tenant/tenants/${tenantId}/iot/alert-rules/${ruleId}`, payload);
}
export function deleteAlertRule(tenantId, ruleId, version) {
    return http.delete(`/tenant/tenants/${tenantId}/iot/alert-rules/${ruleId}`, {
        params: { version },
    });
}
export function listAlerts(tenantId, params = {}) {
    return http.get(`/tenant/tenants/${tenantId}/iot/alerts`, { params });
}
export function ackAlert(tenantId, alertId) {
    return http.post(`/tenant/tenants/${tenantId}/iot/alerts/${alertId}/ack`);
}
