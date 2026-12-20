
import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE_URL = __ENV.BASE_URL || 'http://localhost:8000';

export const options = {
    stages: [
        { duration: '30s', target: 100 },
        { duration: '30s', target: 200 },
        { duration: '30s', target: 300 },
        { duration: '30s', target: 400 },
        { duration: '30s', target: 500 },
        { duration: '60s', target: 600 },
        { duration: '30s', target: 0 },
    ],
};

export default function () {
    const url = `${BASE_URL}/v1/chat/completions`;

    const payload = JSON.stringify({
        model: 'mock-model',
        messages: [
            {
                role: 'user',
                content: 'Simulating sudden traffic spike for AI Gateway incident testing.'
            }
        ]
    });

    const params = {
        headers: {
            'Content-Type': 'application/json',
        },
        timeout: '25s',
    };

    const response = http.post(url, payload, params);

    check(response, {
        'status is 200': (r) => r.status === 200,
    });

    sleep(0.2);
}
