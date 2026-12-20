
import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE_URL = __ENV.BASE_URL || 'http://localhost:8000';

export const options = {
    stages: [
        { duration: '30s', target: 10 },
        { duration: '30s', target: 25 },
        { duration: '30s', target: 50 },
        { duration: '30s', target: 75 },
        { duration: '30s', target: 100 },
        { duration: '30s', target: 120 },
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
                content: 'Hello, this is a load testing request.'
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
