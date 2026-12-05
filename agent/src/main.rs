//! Agente de despliegue. Por ahora solo existe el esqueleto (S0-1);
//! los subcomandos `enroll`, `run` y `status` llegan en S1.

fn main() {
    println!("agent {}", env!("CARGO_PKG_VERSION"));
}

#[cfg(test)]
mod tests {
    #[test]
    fn la_tuberia_de_pruebas_del_agente_funciona() {
        assert_eq!(2 + 2, 4);
    }
}
