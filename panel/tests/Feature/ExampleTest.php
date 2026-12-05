<?php

test('la aplicación responde en la ruta raíz', function () {
    $this->get('/')->assertOk();
});
