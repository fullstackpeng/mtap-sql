import { useAuthStore } from '@/stores/auth.js';

export const permission = {
    mounted(element, binding) {
        const auth = useAuthStore();
        const value = binding.value;
        if (!value) return;
        const required = Array.isArray(value) ? value : [value];
        if (!required.some((code) => auth.permissions.includes(code))) {
            element.style.display = 'none';
        }
    },
};
